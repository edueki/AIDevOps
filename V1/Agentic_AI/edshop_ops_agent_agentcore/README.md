# edshop-ops-agent: the agent and its MCP server inside AgentCore

**The MCP server runs inside the AgentCore container, next to the agent.**
Only the chatbot stays on your EKS cluster.

| | MCP server as its own service | this project |
| --- | --- | --- |
| Agent | AgentCore | AgentCore |
| MCP server | its own pod, behind an internal load balancer | same container as the agent, `127.0.0.1:8002` |
| Agent's network | VPC mode: private subnets and VPC endpoints | `PUBLIC` mode: nothing to create |
| Cluster permission | the MCP pod's ServiceAccount | the agent's IAM role, through an EKS access entry |
| Cluster API endpoint | can be private | **must be public** |

The agent code and the MCP server code are the same in both forms. What differs is the image, the start script and the permissions.

## How it works

```text
you (browser)
  │ https://chat.example.com                  (CNAME at your DNS provider)
  ▼
Application Load Balancer  ◄── created from the Ingress
  │
  ▼        EKS cluster · namespace edshop-ops-agent
Pod edshop-ops-agent-chat: chatbot :8501
  │ invoke_agent_runtime      (login: EKS Pod Identity)
  ▼
Amazon Bedrock AgentCore Runtime, one container
  agent :8080 ──127.0.0.1:8002──► mcp-server
  │                                   │
  ▼                                   ▼  login: the agent's IAM role
Claude on Amazon Bedrock        EKS API endpoint (public) ──► Kubernetes API (read only)
```

When the container starts, `agent/start.sh` does three things: writes a kubeconfig, starts the MCP server, then starts the agent.

| Who | May do | Given by |
| --- | --- | --- |
| the agent's role `edshop-ops-agent-role` | call Claude on Bedrock, find the cluster | IAM policy (`infra/iam/agent-policy.json`) |
| the same role | read namespaces and deployments | EKS access entry → group `edshop-ops-agent-read` → ClusterRole |
| `edshop-ops-agent-chat` pod | call this agent, nothing else | IAM role `edshop-ops-agent-chat-role`, linked with EKS Pod Identity |

## Folders

| Folder | What it is |
| --- | --- |
| `agent/` | `agent.py`, `start.sh` and the Dockerfile of the one AgentCore image |
| `mcp_server/` | The Kubernetes MCP server (copied into that image) |
| `chatbot/` | The chat window (Streamlit) and its Dockerfile |
| `infra/k8s/` | The manifests: access, chatbot, Ingress |
| `infra/iam/` | Trust and permission policies for the roles |
| `infra/cluster-create.sh` | Creates an EKS cluster and deploys the edshopper shop (`infra/edshopper/`) |
| `test/` | Ask the agent without the chatbot: `ask.py`, or the Postman collection |

## What you need

- Docker (running), `kubectl`, `helm`, `curl`, `python3`, AWS CLI v2 (a recent one), and `eksctl` to create a cluster
- An EKS cluster with public subnets and a **public API endpoint** (or create one, below)
- Your account can call `us.anthropic.claude-sonnet-4-6` on Bedrock
- A domain you own, where you can add CNAME records

This costs money while it exists, roughly $1 a day by estimate (the load balancer and its addresses), on top of the cluster, plus AgentCore and Claude per use. [Remove everything](#remove-everything) when you finish.

Run everything from this folder, in **one terminal** (later steps use the variables).

## No cluster yet? Create one

Skip this if you already have a cluster. The script creates `edshopper-ops` (2 small nodes, in your default VPC, no NAT gateway)
and deploys the **edshopper** shop into the namespace `edshopper`. It needs `eksctl` and a running Docker, and takes 15 to 20 minutes.

```bash
./infra/cluster-create.sh
```

For another name, put it in front, and use the same name as `CLUSTER` in step 0:

```bash
CLUSTER=my-cluster ./infra/cluster-create.sh
```

The shop is four services: `web`, `catalog`, `cart` and `payment`. To open it, run this and go to http://localhost:8080:

```bash
kubectl -n edshopper port-forward svc/web 8080:8080
```

The chatbot's **Namespace** box already says `edshopper`, so later you can ask `List the deployments`.

The cluster costs roughly $5 a day by estimate while it exists. [Delete it](#delete-the-cluster) when you finish.

## Step 0. Set your values and check the cluster

Change the cluster name and the chatbot's address. The address must be a **subdomain** of a domain you own.

```bash
export AWS_REGION=us-east-1
export AWS_PAGER=""
export CLUSTER=edshopper-ops
export CHAT_HOST=chat.example.com
export ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
export REGISTRY=${ACCOUNT}.dkr.ecr.${AWS_REGION}.amazonaws.com
export AGENT_IMAGE=${REGISTRY}/edshop-ops-agent:v1
export CHATBOT_IMAGE=${REGISTRY}/edshop-ops-agent-chatbot:v1
```

```bash
aws eks update-kubeconfig --name ${CLUSTER} --region ${AWS_REGION}
```

**Check 1.** The agent connects from outside your VPC, with no fixed IP address. This must show `True` and `0.0.0.0/0`:

```bash
aws eks describe-cluster --name ${CLUSTER} --query "cluster.resourcesVpcConfig.[endpointPublicAccess,publicAccessCidrs]"
```

If it does not, make the endpoint public. The cluster API still needs a valid login, but anyone on the internet can now reach it.
It takes a few minutes:

```bash
aws eks update-cluster-config --name ${CLUSTER} --resources-vpc-config endpointPublicAccess=true,endpointPrivateAccess=true,publicAccessCidrs=0.0.0.0/0
```

```bash
aws eks wait cluster-active --name ${CLUSTER}
```

Run the check above again.

**Check 2.** The cluster must accept access entries. This must show `API` or `API_AND_CONFIG_MAP`:

```bash
aws eks describe-cluster --name ${CLUSTER} --query cluster.accessConfig.authenticationMode --output text
```

Only if it shows `CONFIG_MAP`, run this. It cannot be switched back.

```bash
aws eks update-cluster-config --name ${CLUSTER} --access-config authenticationMode=API_AND_CONFIG_MAP
```

## Step 1. Create the image repositories (ECR)

```bash
aws ecr create-repository --repository-name edshop-ops-agent
```

```bash
aws ecr create-repository --repository-name edshop-ops-agent-chatbot
```

## Step 2. Build and push the two images

AgentCore runs **ARM64**. The chatbot image must match the CPU of your nodes.

```bash
export PLATFORM=linux/$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.architecture}')
```

```bash
aws ecr get-login-password | docker login --username AWS --password-stdin ${REGISTRY}
```

The agent image is built from the **project folder** (note the `.`), because it needs `agent/` and `mcp_server/`.

```bash
docker build --platform linux/arm64 --provenance=false -t ${AGENT_IMAGE} -f agent/Dockerfile .
```

```bash
docker build --platform ${PLATFORM} --provenance=false -t ${CHATBOT_IMAGE} chatbot
```

```bash
docker push ${AGENT_IMAGE}
```

```bash
docker push ${CHATBOT_IMAGE}
```

## Step 3. Create the namespace and the Kubernetes permission

```bash
kubectl apply -f infra/k8s/1-access.yaml
```

## Step 4. Deploy the agent to AgentCore

Create the role the agent runs as:

```bash
aws iam create-role --role-name edshop-ops-agent-role --assume-role-policy-document "$(sed -e "s#ACCOUNT_ID#${ACCOUNT}#g" -e "s#REGION#${AWS_REGION}#g" infra/iam/agent-trust-policy.json)"
```

```bash
aws iam put-role-policy --role-name edshop-ops-agent-role --policy-name agent --policy-document "$(sed -e "s#ACCOUNT_ID#${ACCOUNT}#g" -e "s#REGION#${AWS_REGION}#g" -e "s#CLUSTER_NAME#${CLUSTER}#g" infra/iam/agent-policy.json)"
```

Wait about ten seconds for the role. Then let it into the cluster, as a member of the group `edshop-ops-agent-read`:

```bash
aws eks create-access-entry --cluster-name ${CLUSTER} --principal-arn arn:aws:iam::${ACCOUNT}:role/edshop-ops-agent-role --kubernetes-groups edshop-ops-agent-read
```

Create the agent:

```bash
aws bedrock-agentcore-control create-agent-runtime --agent-runtime-name edshop_ops_agent --agent-runtime-artifact "{\"containerConfiguration\":{\"containerUri\":\"${AGENT_IMAGE}\"}}" --role-arn arn:aws:iam::${ACCOUNT}:role/edshop-ops-agent-role --network-configuration '{"networkMode":"PUBLIC"}' --environment-variables "{\"EKS_CLUSTER\":\"${CLUSTER}\",\"AWS_REGION\":\"${AWS_REGION}\"}"
```

Run this until it says `READY`:

```bash
aws bedrock-agentcore-control list-agent-runtimes --query "agentRuntimes[?agentRuntimeName=='edshop_ops_agent'].status" --output text
```

```bash
export AGENT_ARN=$(aws bedrock-agentcore-control list-agent-runtimes --query "agentRuntimes[?agentRuntimeName=='edshop_ops_agent'].agentRuntimeArn" --output text)
```

Test the agent from your laptop, and ask `List the namespaces`. An empty line ends it.

```bash
pip install boto3
```

```bash
python3 test/ask.py
```

## Step 5. Deploy the chatbot

First set `AGENT_ARN` again. A new terminal has lost it, and an old value points at an agent that no longer exists.
It is safe to repeat, and it must print the ARN of **your current** `edshop_ops_agent`:

```bash
export AGENT_ARN=$(aws bedrock-agentcore-control list-agent-runtimes --query "agentRuntimes[?agentRuntimeName=='edshop_ops_agent'].agentRuntimeArn" --output text); echo ${AGENT_ARN}
```

Install the Pod Identity agent. If it says the add-on already exists, go on.

```bash
aws eks create-addon --cluster-name ${CLUSTER} --addon-name eks-pod-identity-agent
```

The chatbot's role may call this one agent and nothing else:

```bash
aws iam create-role --role-name edshop-ops-agent-chat-role --assume-role-policy-document file://infra/iam/pod-trust-policy.json
```

```bash
aws iam put-role-policy --role-name edshop-ops-agent-chat-role --policy-name invoke --policy-document "$(sed "s#AGENT_ARN_VALUE#${AGENT_ARN}#g" infra/iam/chat-policy.json)"
```

Link the role to the ServiceAccount **before** the Deployment: a pod gets its credentials when it is created.

```bash
aws eks create-pod-identity-association --cluster-name ${CLUSTER} --namespace edshop-ops-agent --service-account edshop-ops-agent-chat --role-arn arn:aws:iam::${ACCOUNT}:role/edshop-ops-agent-chat-role
```

Choose the chat password. Typing is hidden, and the password is kept in a Kubernetes Secret.

```bash
printf 'Chat password: '; read -rs P; echo; kubectl -n edshop-ops-agent create secret generic edshop-ops-agent-login --from-literal=password="$P"; unset P
```

```bash
sed -e "s#CHATBOT_IMAGE#${CHATBOT_IMAGE}#" -e "s#AGENT_ARN_VALUE#${AGENT_ARN}#" infra/k8s/2-chatbot.yaml | kubectl apply -f -
```

```bash
kubectl -n edshop-ops-agent rollout status deployment/edshop-ops-agent-chat
```

Test it **before** it is public. Keep this running, open http://localhost:8501, and ask `List the namespaces`:

```bash
kubectl -n edshop-ops-agent port-forward svc/edshop-ops-agent-chat 8501:80
```

Stop it with Ctrl+C when it works.

## Step 6. Install the AWS Load Balancer Controller

It creates a load balancer from the Ingress. Check whether your cluster already has it:

```bash
kubectl -n kube-system get deployment aws-load-balancer-controller
```

If it is listed, go to step 7. If it says `NotFound`, run these.

```bash
curl -fsSL https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v3.6.3/docs/install/iam_policy.json -o infra/iam/lb-controller-policy.json
```

```bash
aws iam create-policy --policy-name edshop-ops-agent-lb --policy-document file://infra/iam/lb-controller-policy.json
```

```bash
aws iam create-role --role-name edshop-ops-agent-lb --assume-role-policy-document file://infra/iam/pod-trust-policy.json
```

```bash
aws iam attach-role-policy --role-name edshop-ops-agent-lb --policy-arn arn:aws:iam::${ACCOUNT}:policy/edshop-ops-agent-lb
```

```bash
aws eks create-pod-identity-association --cluster-name ${CLUSTER} --namespace kube-system --service-account aws-load-balancer-controller --role-arn arn:aws:iam::${ACCOUNT}:role/edshop-ops-agent-lb
```

```bash
export VPC_ID=$(aws eks describe-cluster --name ${CLUSTER} --query cluster.resourcesVpcConfig.vpcId --output text)
```

```bash
helm upgrade --install aws-load-balancer-controller aws-load-balancer-controller --repo https://aws.github.io/eks-charts --version 3.6.3 -n kube-system --set clusterName=${CLUSTER} --set region=${AWS_REGION} --set vpcId=${VPC_ID} --set serviceAccount.name=aws-load-balancer-controller --wait
```

## Step 7. Get an HTTPS certificate

```bash
export CERT_ARN=$(aws acm request-certificate --domain-name ${CHAT_HOST} --validation-method DNS --query CertificateArn --output text)
```

After a few seconds, show the record that proves the domain is yours:

```bash
aws acm describe-certificate --certificate-arn ${CERT_ARN} --query "Certificate.DomainValidationOptions[0].ResourceRecord"
```

At your DNS provider, add a **CNAME** with that `Name` and `Value`. Then wait until the certificate is issued:

```bash
aws acm wait certificate-validated --certificate-arn ${CERT_ARN}
```

## Step 8. Create the Ingress

```bash
export PUBLIC_SUBNETS=$(aws ec2 describe-subnets --subnet-ids $(aws eks describe-cluster --name ${CLUSTER} --query cluster.resourcesVpcConfig.subnetIds --output text) --filters Name=map-public-ip-on-launch,Values=true --query "Subnets[].SubnetId" --output text | tr '\t' ',')
```

```bash
sed -e "s#CHAT_HOST#${CHAT_HOST}#" -e "s#CERT_ARN#${CERT_ARN}#" -e "s#PUBLIC_SUBNETS#${PUBLIC_SUBNETS}#" infra/k8s/3-ingress.yaml | kubectl apply -f -
```

After a minute or two, the `ADDRESS` column shows the load balancer's name:

```bash
kubectl -n edshop-ops-agent get ingress edshop-ops-agent-chat
```

At your DNS provider, add a second **CNAME**: your chatbot's address → that name.
A few minutes later, open `https://` followed by your address.

## Ask the agent from Postman

1. In Postman, **Import** `test/edshop_ops_agent.postman_collection.json`.
2. Get your agent's ARN:

```bash
aws bedrock-agentcore-control list-agent-runtimes --query "agentRuntimes[?agentRuntimeName=='edshop_ops_agent'].agentRuntimeArn" --output text
```

3. Open the collection, then **Variables**. Set `agent_arn`, `aws_access_key_id` and `aws_secret_access_key`.
   Set `aws_session_token` only if your keys are temporary. Save.
4. Send the three requests in order. Each answer has `answer` and `steps` (the tools used).

Your keys are secrets: type them as **local** values (or use Postman's Vault), never export or commit a collection that holds them,
and do not show them on screen.

## See what happens

```bash
kubectl -n edshop-ops-agent logs deployment/edshop-ops-agent-chat -f
```

The agent **and** the MCP server write to the same log in CloudWatch:

```bash
aws logs tail /aws/bedrock-agentcore/runtimes/$(aws bedrock-agentcore-control list-agent-runtimes --query "agentRuntimes[?agentRuntimeName=='edshop_ops_agent'].agentRuntimeId" --output text)-DEFAULT --follow
```

## If it does not work

| What you see | What to check |
| --- | --- |
| `exec format error`, or the runtime refuses the image | The agent image must be `linux/arm64` (step 2) |
| Agent log: `AccessDeniedException` on `DescribeCluster` | The role policy, and the cluster name in it (step 4) |
| Agent log: `The MCP server stopped` | The error printed just above it |
| Agent log: `401 Unauthorized` from Kubernetes | The access entry (step 4) is missing |
| Agent log: `403 Forbidden` from Kubernetes | `infra/k8s/1-access.yaml`, and the group name in the access entry |
| Agent log: timeout to the EKS endpoint | Check 1 in step 0 |
| `AccessDeniedException` from Bedrock | The role policy, or your account has no access to the model |
| `AccessDeniedException` in the chatbot log | The chatbot may hold an old agent ARN. Run the first command of step 5 again, then its `put-role-policy` and `sed ... kubectl apply` commands, and check the Pod Identity association. Then `kubectl -n edshop-ops-agent rollout restart deployment/edshop-ops-agent-chat` |

## After you change the code

Use a new tag (`v2`) in step 0 and build and push (step 2). A change to the agent **or** to a tool needs this:

```bash
aws bedrock-agentcore-control update-agent-runtime --agent-runtime-id $(aws bedrock-agentcore-control list-agent-runtimes --query "agentRuntimes[?agentRuntimeName=='edshop_ops_agent'].agentRuntimeId" --output text) --agent-runtime-artifact "{\"containerConfiguration\":{\"containerUri\":\"${AGENT_IMAGE}\"}}" --role-arn arn:aws:iam::${ACCOUNT}:role/edshop-ops-agent-role --network-configuration '{"networkMode":"PUBLIC"}' --environment-variables "{\"EKS_CLUSTER\":\"${CLUSTER}\",\"AWS_REGION\":\"${AWS_REGION}\"}"
```

## Remove everything

Delete the Ingress first, while the controller still runs, so the load balancer is removed.

```bash
kubectl -n edshop-ops-agent delete ingress edshop-ops-agent-chat
```

```bash
kubectl delete namespace edshop-ops-agent
```

```bash
kubectl delete clusterrole edshop-ops-agent-read
```

```bash
kubectl delete clusterrolebinding edshop-ops-agent-read
```

```bash
aws bedrock-agentcore-control delete-agent-runtime --agent-runtime-id $(aws bedrock-agentcore-control list-agent-runtimes --query "agentRuntimes[?agentRuntimeName=='edshop_ops_agent'].agentRuntimeId" --output text)
```

```bash
aws eks delete-access-entry --cluster-name ${CLUSTER} --principal-arn arn:aws:iam::${ACCOUNT}:role/edshop-ops-agent-role
```

```bash
aws eks delete-pod-identity-association --cluster-name ${CLUSTER} --association-id $(aws eks list-pod-identity-associations --cluster-name ${CLUSTER} --namespace edshop-ops-agent --query "associations[0].associationId" --output text)
```

```bash
aws iam delete-role-policy --role-name edshop-ops-agent-chat-role --policy-name invoke
```

```bash
aws iam delete-role --role-name edshop-ops-agent-chat-role
```

```bash
aws iam delete-role-policy --role-name edshop-ops-agent-role --policy-name agent
```

```bash
aws iam delete-role --role-name edshop-ops-agent-role
```

```bash
aws ecr delete-repository --repository-name edshop-ops-agent --force
```

```bash
aws ecr delete-repository --repository-name edshop-ops-agent-chatbot --force
```

The certificate and your two DNS records: delete them if you no longer need them.

```bash
aws acm delete-certificate --certificate-arn ${CERT_ARN}
```

Only if **you** installed the load balancer controller in step 6, and nothing else uses it:

```bash
helm uninstall aws-load-balancer-controller -n kube-system
```

```bash
aws eks delete-pod-identity-association --cluster-name ${CLUSTER} --association-id $(aws eks list-pod-identity-associations --cluster-name ${CLUSTER} --namespace kube-system --service-account aws-load-balancer-controller --query "associations[0].associationId" --output text)
```

```bash
aws iam detach-role-policy --role-name edshop-ops-agent-lb --policy-arn arn:aws:iam::${ACCOUNT}:policy/edshop-ops-agent-lb
```

```bash
aws iam delete-role --role-name edshop-ops-agent-lb
```

```bash
aws iam delete-policy --policy-arn arn:aws:iam::${ACCOUNT}:policy/edshop-ops-agent-lb
```

The Pod Identity add-on stays, because other applications may use it.

## Delete the cluster

Only if you created it with `cluster-create.sh` and no other project uses it. Do "Remove everything" first.
The script refuses to run while a load balancer is left, and asks you to type the cluster's name.

```bash
./infra/cluster-delete.sh
```

## Good to know

- One role can now call Bedrock **and** read the cluster. Keep the cluster permission read only.
- Each chat session gets its own small virtual machine, with its own agent and MCP server. Memory is lost after 15 minutes without questions.
- Nothing restarts the MCP server if it stops while the agent runs. A new chat session starts a fresh one.
- The MCP server cannot be shared with other agents. If you need that, run it as its own service: a separate pod that the agent calls over the network.
- The chatbot has one shared password. That is enough for a demo; for real users, add a login service such as Amazon Cognito.
