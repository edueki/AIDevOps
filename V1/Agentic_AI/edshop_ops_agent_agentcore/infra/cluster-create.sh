#!/usr/bin/env bash
# Creates the EKS cluster (2 nodes, in your default VPC, no NAT gateway) and deploys edshopper. Safe to run again.
# Takes 15 to 20 minutes the first time, and costs money until you run cluster-delete.sh.
#
#   ./infra/cluster-create.sh                      or, with another name:   CLUSTER=my-name ./infra/cluster-create.sh
set -euo pipefail
cd "$(dirname "$0")"
export AWS_PAGER=""
CLUSTER="${CLUSTER:-edshopper-ops}"
AWS_REGION="${AWS_REGION:-us-east-1}"
export AWS_REGION
K8S_VERSION="${K8S_VERSION:-1.36}"           # keep it in standard support: aws eks describe-cluster-versions
NODE_TYPE="${NODE_TYPE:-t3.medium}"
SHOP_TAG=v1                                  # change it when you change edshopper/, so the nodes pull the new image

for tool in aws eksctl kubectl docker; do
  command -v $tool >/dev/null || { echo "Missing tool: $tool"; exit 1; }
done
# Check now, not after 20 minutes: the shop image needs a running Docker
docker info >/dev/null 2>&1 || { echo "Docker is not running. Start it, then run this again."; exit 1; }
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)

echo "== 1. EKS cluster $CLUSTER in $AWS_REGION"
if aws eks describe-cluster --name "$CLUSTER" >/dev/null 2>&1; then
  echo "It already exists."
else
  VPC_ID=$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)
  [ "$VPC_ID" != "None" ] || { echo "No default VPC. Create one: aws ec2 create-default-vpc"; exit 1; }
  # two public subnets of the default VPC, in two zones
  SUBNETS=$(aws ec2 describe-subnets --filters Name=vpc-id,Values="$VPC_ID" Name=default-for-az,Values=true \
    --query 'sort_by(Subnets,&AvailabilityZone)[0:2].[AvailabilityZone,SubnetId]' --output text)
  read -r AZ1 SUBNET1 <<< "$(echo "$SUBNETS" | sed -n 1p)"
  read -r AZ2 SUBNET2 <<< "$(echo "$SUBNETS" | sed -n 2p)"
  eksctl create cluster -f - <<YAML
apiVersion: eksctl.io/v1alpha5
kind: ClusterConfig
metadata:
  name: ${CLUSTER}
  region: ${AWS_REGION}
  version: "${K8S_VERSION}"
accessConfig:
  authenticationMode: API_AND_CONFIG_MAP      # allows EKS access entries
vpc:
  id: ${VPC_ID}
  subnets:
    public:
      ${AZ1}: { id: ${SUBNET1} }
      ${AZ2}: { id: ${SUBNET2} }
  clusterEndpoints:
    publicAccess: true                        # so you, and an agent outside the VPC, can reach the API
    privateAccess: true
managedNodeGroups:
  - name: workers
    instanceType: ${NODE_TYPE}
    desiredCapacity: 2
    minSize: 2
    maxSize: 2
    volumeSize: 30
    privateNetworking: false
addons:
  - name: vpc-cni
  - name: coredns
  - name: kube-proxy
  - name: eks-pod-identity-agent
YAML
fi
aws eks update-kubeconfig --name "$CLUSTER"

echo "== 2. edshopper image"
REGISTRY="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com"
IMAGE="$REGISTRY/edshopper-shop:$SHOP_TAG"
aws ecr describe-repositories --repository-names edshopper-shop >/dev/null 2>&1 \
  || aws ecr create-repository --repository-name edshopper-shop >/dev/null
aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
PLATFORM="linux/$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.architecture}')"      # the nodes' CPU, not your laptop's
docker build --platform "$PLATFORM" --provenance=false -t "$IMAGE" edshopper
docker push "$IMAGE"

echo "== 3. Deploy edshopper"
sed "s|image: IMAGE$|image: $IMAGE|" edshopper/shop.yaml | kubectl apply -f -
for name in web catalog cart payment; do
  kubectl -n edshopper rollout status "deployment/$name" --timeout=180s
done
kubectl -n edshopper get deployments

echo
echo "Ready. To open the shop:  kubectl -n edshopper port-forward svc/web 8080:8080   then http://localhost:8080"
