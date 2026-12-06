"""The ops agent on Amazon Bedrock AgentCore Runtime, with its MCP server in the same container.
Lines marked CHANGED differ from the same agent run as a plain FastAPI service (POST /ask).
AgentCore sends every request to POST /invocations on port 8080.

Request:   {"query": "List the namespaces", "namespace": "edshopper"}
Response:  {"answer": "...", "steps": ["list_namespaces"]}
"""
import os

from bedrock_agentcore.runtime import BedrockAgentCoreApp               # CHANGED: replaces FastAPI and uvicorn
from langchain.agents import create_agent
from langchain_aws import ChatBedrockConverse
from langchain_core.prompts import ChatPromptTemplate
from langchain_mcp_adapters.client import MultiServerMCPClient
from langgraph.checkpoint.memory import InMemorySaver

MODEL = "us.anthropic.claude-sonnet-4-6"
SYSTEM = ("You are an operations agent for Kubernetes. Use the tools to answer. "
          "Call as many tools as you need, one after another, before you answer. Restart something only when the user asks.")

PROMPT = ChatPromptTemplate.from_template("In the {namespace} namespace: {query}")

MCP_URL = os.getenv("MCP_URL", "http://127.0.0.1:8002/mcp")             # the MCP server runs in this same container (see start.sh)
mcp = MultiServerMCPClient({"eks": {"transport": "streamable_http", "url": MCP_URL}})
claude = ChatBedrockConverse(model=MODEL, region_name="us-east-1", max_tokens=2048)
memory = InMemorySaver()

app = BedrockAgentCoreApp()


@app.entrypoint                                                         # CHANGED: was @app.post("/ask")
async def ask(payload, context):
    tools = await mcp.get_tools()
    agent = create_agent(claude, tools, system_prompt=SYSTEM, checkpointer=memory)
    chain = PROMPT | agent
    thread = {"configurable": {"thread_id": context.session_id or "default"}}      # CHANGED: AgentCore gives the session id
    response = await chain.ainvoke({"namespace": payload.get("namespace", "default"), "query": payload["query"]}, thread)
    messages = response["messages"]                                     # the whole conversation: earlier questions and answers too
    this_turn = messages[max(i for i, m in enumerate(messages) if m.type == "human"):]      # only the messages of this question
    steps = [call["name"] for message in this_turn for call in getattr(message, "tool_calls", [])]
    return {"answer": messages[-1].text, "steps": steps}


if __name__ == "__main__":
    app.run()                                                           # CHANGED: port 8080
