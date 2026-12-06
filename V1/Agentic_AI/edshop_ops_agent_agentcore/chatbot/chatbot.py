"""The chat window, on Kubernetes. It calls the agent on AgentCore with the pod's IAM role (EKS Pod Identity).
On your laptop:   AGENT_ARN=... CHAT_PASSWORD=test streamlit run chatbot.py
"""
import hmac
import json
import os
import uuid

import boto3
import streamlit as st
from botocore.config import Config

AGENT_ARN = os.environ["AGENT_ARN"]
agentcore = boto3.client("bedrock-agentcore", region_name=AGENT_ARN.split(":")[3],
                         config=Config(read_timeout=300, retries={"total_max_attempts": 1}))

st.title("edshop Operations Agent")

# ---------------- Login: this page is on the internet ----------------
if not st.session_state.get("logged_in"):
    password = st.text_input("Password", type="password")
    if password and hmac.compare_digest(password.encode(), os.environ["CHAT_PASSWORD"].encode()):
        st.session_state.logged_in = True
        st.rerun()
    if password:
        st.error("Wrong password")
    st.stop()

# ---------------- Chat ----------------
if "session_id" not in st.session_state:
    st.session_state.session_id = str(uuid.uuid4())                 # same id = same conversation. At least 33 characters
    st.session_state.messages = []                                  # only to draw the chat on screen; the agent has its own copy

namespace = st.sidebar.text_input("Namespace", "edshopper")     # fills the {namespace} of the prompt template
if st.sidebar.button("New chat"):
    st.session_state.session_id = str(uuid.uuid4())
    st.session_state.messages = []

for message in st.session_state.messages:
    with st.chat_message(message["role"]):
        st.write(message["text"])

query = st.chat_input("Ask about your Kubernetes resources")
if query:
    with st.chat_message("user"):
        st.write(query)
    with st.chat_message("assistant"):
        with st.spinner("The agent is working..."):
            response = agentcore.invoke_agent_runtime(agentRuntimeArn=AGENT_ARN, runtimeSessionId=st.session_state.session_id,
                                                      payload=json.dumps({"query": query, "namespace": namespace}))
            reply = json.loads(response["response"].read())
        st.write(reply["answer"])
        st.caption("Tools used: " + ", ".join(reply["steps"]))
    st.session_state.messages += [{"role": "user", "text": query}, {"role": "assistant", "text": reply["answer"]}]
