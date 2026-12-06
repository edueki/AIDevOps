"""Call the agent on AgentCore from your laptop, without the chatbot. Your AWS credentials are the login.
Run:   pip install boto3 && python test/ask.py          (an empty line ends it)
"""
import json
import uuid

import boto3

control = boto3.client("bedrock-agentcore-control", region_name="us-east-1")
agent_arn = next(r["agentRuntimeArn"] for r in control.list_agent_runtimes()["agentRuntimes"] if r["agentRuntimeName"] == "edshop_ops_agent")

client = boto3.client("bedrock-agentcore", region_name="us-east-1")
session_id = str(uuid.uuid4())                      # same id = same conversation, so the agent remembers

while query := input("\nYou: "):
    response = client.invoke_agent_runtime(agentRuntimeArn=agent_arn, runtimeSessionId=session_id,
                                           payload=json.dumps({"query": query, "namespace": "edshopper"}))
    result = json.loads(response["response"].read())
    print("Agent:", result["answer"])
    print("Tools used:", ", ".join(result["steps"]))
