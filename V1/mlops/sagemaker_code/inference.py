"""The code that runs inside the SageMaker endpoint.

SageMaker calls these four functions in this order for every request:
model_fn once at start, then input_fn -> predict_fn -> output_fn for each request.
"""
import json
import os

import joblib


def model_fn(model_dir):
    return joblib.load(os.path.join(model_dir, "model.joblib"))


def input_fn(request_body, content_type):
    return json.loads(request_body)["reviews"]


def predict_fn(reviews, model):
    return model.predict(reviews).tolist()


def output_fn(sentiments, accept):
    return json.dumps({"sentiments": sentiments}), "application/json"
