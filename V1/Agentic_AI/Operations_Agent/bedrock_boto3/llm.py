"""Session 10.1, part 1: ask Claude a question on Amazon Bedrock with boto3 (the AWS SDK). No agent, no tools, no AgentCore.
Run:   python session10_1_bedrock_llm/bedrock_call.py
"""
import os

import boto3

MODEL = os.getenv("MODEL_ID", "us.anthropic.claude-sonnet-4-6")         # a Bedrock inference profile id (README, step 1). Use one your account can call

bedrock = boto3.client("bedrock-runtime", region_name=os.getenv("AWS_REGION", "us-east-1"))   # no API key: boto3 signs the call with your AWS login
response = bedrock.converse(
    modelId=MODEL,
    inferenceConfig={"maxTokens": 1024},
    messages=[{"role": "user", "content": [{"text": "In one sentence, what does CrashLoopBackOff mean in Kubernetes?"}]}],
)
for block in response["output"]["message"]["content"]:                  # the reply is a list of blocks: take the text one
    if "text" in block:
        print(block["text"])
