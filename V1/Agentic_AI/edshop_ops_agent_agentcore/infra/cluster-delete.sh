#!/usr/bin/env bash
# Deletes the cluster and the edshopper image. First run "Remove everything" in the README, for the agent's own resources.
set -euo pipefail
export AWS_PAGER=""
CLUSTER="${CLUSTER:-edshopper-ops}"
AWS_REGION="${AWS_REGION:-us-east-1}"
export AWS_REGION

aws eks update-kubeconfig --name "$CLUSTER" >/dev/null

# A load balancer made by Kubernetes would stay behind, and keep costing money, if the cluster went first
INGRESSES=$(kubectl get ingress -A -o name)
BALANCERS=$(kubectl get service -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}')
if [ -n "$INGRESSES$BALANCERS" ]; then
  echo "These still have a load balancer. Delete them first, then run this again:"
  kubectl get ingress -A
  echo "$BALANCERS"
  exit 1
fi

echo "This deletes the cluster $CLUSTER with everything in it (every project that uses it), and the ECR repository edshopper-shop."
read -r -p "Type the cluster name to confirm: " CONFIRM
[ "$CONFIRM" = "$CLUSTER" ] || { echo "Does not match. Nothing deleted."; exit 1; }

eksctl delete cluster --name "$CLUSTER" --region "$AWS_REGION" --wait
aws ecr delete-repository --repository-name edshopper-shop --force >/dev/null 2>&1 || true
echo "Done."
