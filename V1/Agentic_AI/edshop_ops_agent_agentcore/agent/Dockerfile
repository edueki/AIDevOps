# One image: the agent AND the Kubernetes MCP server. AgentCore runs ARM64 images on port 8080.
# Build from the project folder:  docker build -f agent/Dockerfile .
FROM public.ecr.aws/docker/library/python:3.12-slim
ENV PYTHONUNBUFFERED=1 DOCKER_CONTAINER=1
WORKDIR /app

# Two Python environments, because the package versions clash: the agent needs mcp 1.x, the MCP server mcp 2.x
COPY agent/requirements.txt agent-requirements.txt
COPY mcp_server/requirements.txt mcp-requirements.txt
RUN python -m venv /opt/agent && /opt/agent/bin/pip install --no-cache-dir -r agent-requirements.txt
RUN python -m venv /opt/mcp && /opt/mcp/bin/pip install --no-cache-dir -r mcp-requirements.txt awscli

COPY agent/agent.py agent/start.sh mcp_server/k8s_mcp_server.py ./

USER 1000
EXPOSE 8080
CMD ["sh", "start.sh"]
