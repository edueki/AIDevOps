#!/bin/sh
# Runs inside the AgentCore container: log in to EKS, start the MCP server, then start the agent.
set -e
export HOME=/tmp KUBECONFIG=/tmp/kubeconfig
export PATH="$PATH:/opt/mcp/bin"            # the "aws" command is here; the kubeconfig calls it for a login token

aws eks update-kubeconfig --name "$EKS_CLUSTER" --region "$AWS_REGION" --kubeconfig "$KUBECONFIG"

/opt/mcp/bin/python k8s_mcp_server.py &     # listens on 127.0.0.1:8002, reachable only inside this container
MCP_PID=$!

# wait until it listens, so that the first question does not arrive too early
until /opt/agent/bin/python -c "import socket; socket.create_connection(('127.0.0.1', 8002), 1)" 2>/dev/null; do
  kill -0 $MCP_PID 2>/dev/null || { echo "The MCP server stopped. See its error above."; exit 1; }
  sleep 0.5
done

exec /opt/agent/bin/python agent.py         # port 8080
