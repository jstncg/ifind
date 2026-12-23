#!/usr/bin/env python3
"""Stands in for the companies of mac/sender.swift in ask-sender.sh, as their documentation of December 2026 describes them: http://127.0.0.1:PORT/api.openai.com/v1/responses and so on.
Usage: fake-company.py NOTES KEY     prints its port. Each request becomes a line of JSON in NOTES: without the key, but with a word on whether the very key stood in its place, and nowhere else.
What it plays is the end of the key: KEY-wrong, KEY-many (see NO and stream). With KEY alone all is fine. A request that the company would not take gets 400, and NOTES says why.
A ChatGPT plan has tokens instead of a key: plan-KEY.1 to ask with, for an hour, and again-KEY.1, which is good for one renewal and gives plan-KEY.2 and again-KEY.2. What the sign-in plays stands behind
the address that the sender opens: &play=nonce (see AUTH). Whoever calls that address is the browser of a reader who says yes at once."""
import base64, hashlib, json, re, secrets, socket, subprocess, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, urlencode

NOTES, KEY = sys.argv[1:3]
WHO = {"api.anthropic.com": "claude", "api.openai.com": "chatgpt", "generativelanguage.googleapis.com": "gemini", "openrouter.ai": "openrouter", "api.grok.com": "grok", "api.groq.com": "groq", "api.deepseek.com": "deepseek", "api.mistral.ai": "mistral"}
CHAT = {"openrouter": "api/v1/", "grok": "v1/", "groq": "openai/v1/", "deepseek": "", "mistral": "v1/"} # those that speak as OpenAI once did, and where
BEST = {"claude": "claude-sonnet-5-6", "chatgpt": "gpt-6.2-sol", "gemini": "gemini-helium", "openrouter": "anthropic/claude-sonnet-5.6", "grok": "grok-4.7", "groq": "openai/gpt-oss-120b", "deepseek": "deepseek-flash", "mistral": "mistral-large-4-0"}
lock = threading.Lock()
def note(**what):
    with lock, open(NOTES, "a") as f: f.write(json.dumps(what, ensure_ascii=False) + "\n")

# ---------- what the companies answer when it does not work: the status, their code, their words ----------
NO = {
    "wrong": {"claude": (401, "authentication_error", "invalid bearer token: {key}"), "chatgpt": (401, "invalid_api_key", "Incorrect API key provided: {key}. You can find your API key at https://platform.openai.com/account/api-keys."), "gemini": (401, "authentication", "The API key {key} is invalid."),
              "openrouter": (401, "authentication", "User not found."), "grok": (400, "Client specified an invalid argument", "Incorrect API key provided: {key}. You can obtain an API key from https://console.x.ai."), "groq": (401, "invalid_api_key", "Invalid API Key"),
              "deepseek": (401, "authentication_error", "Authentication Fails, Your api key: {key} is invalid"), "mistral": (401, "", "Invalid API Key"), "plan": (401, "subscription_sharing_invalid_user", "The subscriber context could not be validated.")},
    "broke": {"claude": (402, "billing_error", "Check your payment details."), "chatgpt": (429, "credit_balance_exhausted", "The balance for this request is depleted."), "gemini": (402, "payment_required", "Your Prepay credit balance is depleted."),
              "openrouter": (402, "payment_required", "Insufficient credits. Add more using https://openrouter.ai/credits"), "grok": (403, "The caller does not have permission to execute the specified operation", "Your newly created team doesn't have any credits yet."),
              "groq": (400, "blocked_api_access", "Access is blocked."), "deepseek": (402, "unknown_error", "Insufficient Balance"), "mistral": (402, "2308", "Out of credits. Top up your balance to restore access."), "plan": (429, "subscription_sharing_usage_limit_exceeded", "The limit is reached.")},
    "limit": {"claude": (429, "rate_limit_error enforced_spend_limit_reached", "You have reached your API usage limits: ..."), "chatgpt": (429, "api_key_spend_limit_exceeded", "Your project API key reached its monthly hard spend limit."), "gemini": (400, "failed_precondition", "The free tier is not available here. Please enable billing on your project."),
              "openrouter": (403, "permission_denied openrouter_key_limit", "Key limit exceeded (monthly limit)."), "grok": (429, "Some resource has been exhausted", "Your team has either used all available credits or reached its monthly spending limit. Please purchase more credits."),
              "groq": (400, "blocked_api_access", "The spend limit is reached."), "deepseek": (402, "unknown_error", "Insufficient Balance"), "mistral": (402, "2309", "Your organization has reached its monthly spending limit."), "plan": (429, "subscription_sharing_usage_limit_exceeded", "A limit for this app is reached.")},
    "low": {"claude": (400, "invalid_request_error", "Your credit balance is too low to access the Anthropic API. Please go to Plans & Billing."), "chatgpt": (429, "insufficient_quota", "You exceeded your current quota, please check your plan and billing details."), "gemini": (403, "permission_denied", "Your project has a billing issue."),
            "openrouter": (402, "payment_required", "This request requires more credits, or fewer max_tokens. You requested up to 10000 tokens, but can only afford 120."), "grok": (429, "Some resource has been exhausted", "Your team has used all available credits."),
            "groq": (400, "blocked_api_access", "Please check your billing."), "deepseek": (402, "unknown_error", "Insufficient Balance"), "mistral": (402, "2303", "API budget exhausted."), "plan": (429, "subscription_sharing_usage_limit_exceeded", "The limit is reached.")},
    "many": {"claude": (429, "rate_limit_error", "This request would exceed your organization's rate limit of 30,000 input tokens per minute."), "chatgpt": (429, "rate_limit_exceeded", "Rate limit reached. Add a payment method at https://platform.openai.com/settings/organization/billing."), "gemini": (429, "rate_limit_exceeded", "You exceeded your current quota, please check your plan and billing details."),
             "openrouter": (429, "rate_limit_exceeded", "Rate limit exceeded: free-models-per-min."), "grok": (429, "slow_down", "Too many requests. Slow down."), "groq": (429, "rate_limit_exceeded", "Rate limit reached on tokens per minute (TPM). Need more tokens? Upgrade today at https://console.groq.com/settings/billing"),
             "deepseek": (429, "rate_limit_reached_error", "Rate limit reached."), "mistral": (429, "1300", "Rate limit exceeded"), "plan": (429, "rate_limit_exceeded", "Rate limit reached.")},
    "gone": {"claude": (404, "not_found_error", "model: nobody"), "chatgpt": (404, "model_not_found", "The model does not exist or you do not have access to it."), "gemini": (404, "model_not_found", "The model was not found."),
             "openrouter": (400, "invalid_request", "nobody/none is not a valid model ID"), "grok": (404, "Some requested entity was not found", "The model nobody does not exist or your team does not have access to it."), "groq": (400, "model_decommissioned", "The model `nobody` has been decommissioned and is no longer supported."),
             "deepseek": (400, "invalid_request_error", "Model Not Exist"), "mistral": (400, "1500", "Invalid model: nobody"), "plan": (400, "subscription_sharing_unsupported_capability model", "This model is not supported.")},
    "much": {"claude": (400, "invalid_request_error", "prompt is too long: 1200000 tokens > 1000000 maximum"), "chatgpt": (400, "context_length_exceeded", "Your input exceeds the context window of this model."), "gemini": (400, "invalid_request", "The input token count (1200000) exceeds the maximum number of tokens allowed (1048576)."),
             "openrouter": (400, "context_length_exceeded", "This endpoint's maximum context length is 1000000 tokens. However, you requested about 1200000 tokens."), "grok": (400, "Client specified an invalid argument", "This model's maximum prompt length is 500000 but the request contains 1200000 tokens."),
             "groq": (400, "context_length_exceeded", "Please reduce the length of the messages or completion."), "deepseek": (400, "invalid_request_error", "This model's maximum context length is 1048576 tokens. However, you requested 1200000 tokens."),
             "mistral": (400, "3059", "The prompt is longer than this model reads."), "plan": (400, "context_length_exceeded", "Your input exceeds the context window of this model.")},
    "closed": {"claude": (403, "permission_error", "Not allowed for this credential."), "chatgpt": (403, "unsupported_country_region_territory", "Country, region, or territory not supported."), "gemini": (403, "permission_denied", "Your project has been denied access."),
               "openrouter": (403, "permission_denied", "Only management keys can perform this operation"), "grok": (403, "The caller does not have permission to execute the specified operation", "Your team is blocked."), "groq": (403, "permissions_error", "This is blocked for the project."),
               "deepseek": (403, "permission_error", "Not allowed."), "mistral": (403, "2305", "Organization is inactive."), "plan": (403, "", "This serving region is not permitted.")},
    "odd": {"claude": (400, "invalid_request_error", "messages: at least one message is required"), "chatgpt": (400, "unsupported_parameter", "Unsupported parameter."), "gemini": (400, "parameter_unknown", "Unknown parameter."),
            "openrouter": (400, "invalid_request", "Invalid request parameters"), "grok": (422, "Failed to deserialize the JSON body into the target type", "missing field"), "groq": (422, "invalid_request_error", "Semantic errors."), "deepseek": (422, "invalid_request_error", "Invalid parameters."),
            "mistral": (422, "invalid_request_message_order", "Expected last role User or Tool."), "plan": (400, "subscription_sharing_unsupported_capability max_output_tokens", "This field is not supported.")},
    "fault": {"claude": (529, "overloaded_error", "Overloaded"), "chatgpt": (503, "server_is_overloaded", "The model is overloaded."), "gemini": (503, "service_unavailable", "The service is overloaded."),
              "openrouter": (502, "provider_unavailable", "Provider returned error"), "grok": (503, "The service is currently unavailable", "Service temporarily unavailable."), "groq": (503, "service_unavailable", "Service Unavailable"), "deepseek": (503, "service_unavailable_error", "Service is too busy."),
              "mistral": (500, "1000", "Internal server error"), "plan": (503, "subscription_sharing_usage_unavailable", "Usage could not be checked.")},
}
NO["nobody"] = {"openrouter": (404, "not_found", "No endpoints found matching your data policy. Configure: https://openrouter.ai/settings/privacy")}
NO["none"] = {"openrouter": (503, "provider_unavailable", "There is no available model provider that meets your routing requirements")}
# more than this key may send in a minute, with this one question; and the same in the words of a limit that others have used up
NO["minute"] = {"groq": (413, "rate_limit_exceeded", "Request too large for model `some-model` on tokens per minute (TPM): Limit 8000, Requested 90000, please reduce your message size and try again."), "claude": (429, "rate_limit_error", "This request would exceed your organization's rate limit of 50 input tokens per minute."),
    "chatgpt": (429, "rate_limit_exceeded", "Request too large for some-model on tokens per min (TPM): Limit 30000, Requested 90000. The input or output tokens must be reduced in order to run successfully."),
    "gemini": (429, "rate_limit_exceeded", "You exceeded your current quota. * Quota exceeded for metric: generate_content_free_tier_input_token_count, limit: 50"), "deepseek": (429, "rate_limit_reached_error", "Rate limit reached on tokens per minute (TPM): Limit 8,000, Used 0, Requested 90,000.")}
NO["used"] = {"groq": (429, "rate_limit_exceeded", "Rate limit reached for model `some-model` on tokens per minute (TPM): Limit 8000, Used 7900, Requested 700. Please try again in 4.5s."), "claude": (429, "rate_limit_error", "This request would exceed your organization's rate limit of 30,000 input tokens per minute."),
    "chatgpt": (429, "rate_limit_exceeded", "Rate limit reached for some-model on tokens per min (TPM): Limit 30000, Used 29900, Requested 700."), "gemini": (429, "rate_limit_exceeded", "You exceeded your current quota. * Quota exceeded for metric: generate_content_free_tier_requests, limit: 10")}
NO["down"] = {"openrouter": (503, "provider_overloaded", "Provider returned error")}
NO["flagged"] = {"openrouter": (403, "content_policy_violation", "This model requires moderation, and your input was flagged for harassment"), "grok": (403, "The caller does not have permission to execute the specified operation", "Content violates usage guidelines."), "deepseek": (400, "invalid_request_error", "Content Exists Risk")}
NO["stranger"] = {"plan": (403, "subscription_sharing_user_not_eligible", "Not available for this workspace.")}
NO["disconnected"] = {"plan": (403, "chatpass_v2_scope_not_authorized", "The permission does not cover this.")}
NO["unthinking"] = {"mistral": (400, "3051", "reasoning_effort is not enabled for this model"), "groq": (400, "invalid_request_error", "`reasoning_effort` is not supported with this model")} # only while they are asked to think little
def trouble(who, code, words, path="", status=400):
    kind, more = (code.split() + ["", ""])[:2]
    if who == "openrouter": return {"error": {"code": status, "message": words, "metadata": {"error_type": kind, **({"limit_source": more} if more else {})}}}
    if who == "grok": return {"code": code, "error": words}
    if who == "groq": return {"error": {"message": words, "type": "invalid_request_error", "code": code}}
    if who == "deepseek": return {"error": {"message": words, "type": code, "param": None, "code": "invalid_request_error"}}
    if who == "mistral": return {"object": "error", "message": words, "type": "invalid_request", "param": None, "code": code} if code else {"detail": words}
    if who == "plan": return {"error": {"message": words, "type": "invalid_request_error", "param": more or None, "code": kind}} if code else {"detail": words}
    if who == "claude": kind, *more = code.split(); return {"type": "error", "error": {"type": kind, "message": words, **({"details": {"error_code": more[0]}} if more else {})}, "request_id": "req_made_up"}
    if who == "chatgpt": return {"error": {"message": words, "type": "insufficient_quota" if "exhausted" in code or "spend" in code else "invalid_request_error", "param": None, "code": code}}
    if code == "authentication" and "/models" in path: # the list is older than the rest of this API, and has other errors
        return {"error": {"code": 400, "message": "API key not valid. Please pass a valid API key.", "status": "INVALID_ARGUMENT", "details": [{"@type": "type.googleapis.com/google.rpc.ErrorInfo", "reason": "API_KEY_INVALID"}]}}
    return {"error": {"code": code, "message": words}}

# ---------- what they take: each field from the documentation, and nothing else ----------
def strict(s): # a form that all three keep to: every object names all its fields and allows no other
    if s.get("type") == "object" and (s.get("additionalProperties") is not False or sorted(s["required"]) != sorted(s["properties"])): return False
    return all(strict(x) for x in [*s.get("properties", {}).values(), *([s["items"]] if "items" in s else [])])
def wrong(who, head, b):
    has = lambda o, *names: set(o) == set(names)
    if head.get("content-type") != "application/json": return "content-type"
    if who == "claude":
        if not has(b, "model", "max_tokens", "stream", "system", "messages", "output_config"): return f"fields {sorted(b)}"
        f = b["output_config"].get("format", {}); ok = head.get("anthropic-version") == "2026-10-21" and b["max_tokens"] > 0 and [m["role"] for m in b["messages"]] == ["user"] and b["output_config"]["effort"] == "low"
    elif who in CHAT:
        if not has(b, "model", "stream", "messages", "response_format", *{"openrouter": ["max_tokens", "reasoning", "provider"], "grok": ["max_completion_tokens", "reasoning_effort"], "groq": ["max_completion_tokens", "reasoning_effort", "include_reasoning"]}.get(who, ["max_tokens", "reasoning_effort"])) \
            and not ("reasoning_effort" not in b and who in NO["unthinking"]): return f"fields {sorted(b)}"
        ok = [m["role"] for m in b["messages"]] == ["system", "user"] and b.get("reasoning_effort", "low") == "low" and b.get("include_reasoning", False) is False and (b.get("max_tokens") or b["max_completion_tokens"]) > 0
        if who == "openrouter": ok = ok and b["reasoning"] == {"effort": "low", "exclude": True} and b["provider"] == {"data_collection": "deny", "require_parameters": True}
        if who == "deepseek": # it knows no form, so that stands in the rules, with the word JSON
            rules = b["messages"][0]["content"]; f = {"type": "json_schema", "schema": json.loads(rules[rules.index("{"):])}; ok = ok and b["response_format"] == {"type": "json_object"} and "JSON" in rules
        else: f = {**b["response_format"]["json_schema"], "type": b["response_format"]["type"]}; ok = ok and f["strict"] is True and re.fullmatch(r"[\w-]{1,64}", f["name"])
    elif who == "plan":
        if not has(b, "model", "stream", "store", "instructions", "input", "reasoning", "text"): return f"fields {sorted(b)}" # max_output_tokens is refused here
        f = b["text"]["format"]; ok = b["store"] is False and [m["role"] for m in b["input"]] == ["user"] and b["reasoning"] == {"effort": "low"} and f.get("strict") is True
    elif who == "chatgpt":
        if not has(b, "model", "max_output_tokens", "stream", "store", "instructions", "input", "reasoning", "text"): return f"fields {sorted(b)}"
        f = b["text"]["format"]; ok = b["store"] is False and [m["role"] for m in b["input"]] == ["user"] and b["reasoning"] == {"effort": "low"} and f.get("strict") is True and re.fullmatch(r"[\w-]{1,64}", f["name"])
    else:
        if not has(b, "model", "stream", "store", "system_instruction", "input", "generation_config", "response_format"): return f"fields {sorted(b)}"
        f = b["response_format"]; ok = b["store"] is False and has(b["generation_config"], "thinking_level", "max_output_tokens") and b["generation_config"]["thinking_level"] == "low" and f.get("mime_type") == "application/json" and f["type"] == "text"
        f = {**f, "type": "json_schema"}
    return "" if ok and b["stream"] is True and f.get("type") == "json_schema" and strict(f["schema"]) else "values"

# ---------- the models that a key gets, some of them no good for a question ----------
def models(who, later):
    if who == "plan":
        rows = [("gpt-9-nova", "GPT-9 Nova", "list")] if later else [("gpt-6.3-astra", "GPT-6.3 Astra", "list"), ("gpt-6.2-sol", "GPT-6.2 Sol", "list"), ("gpt-6.2-codex", "GPT-6.2 Codex", "list"), ("gpt-6.1-sol", "GPT-6.1 Sol", "list"), ("gpt-6-luna", "GPT-6 Luna", "list"), ("gpt-6-secret", "GPT-6 Secret", "hide")]
        return {"models": [{"slug": i, "display_name": n, "visibility": v} for i, n, v in rows]}
    if who == "openrouter": # everybody gets this list, also without a key
        fine = ["include_reasoning", "max_tokens", "reasoning", "response_format", "structured_outputs", "temperature"]
        row = lambda id, name, age, size=1000000, can=fine, out=("text",), efforts=("high", "low"), end=None: {"id": id, "name": name, "created": 1797800000 - age * 100000, "context_length": size, "architecture": {"input_modalities": ["text", "image"], "output_modalities": list(out)},
            "supported_parameters": can, "expiration_date": end, "reasoning": {"mandatory": False, "supported_efforts": efforts and list(efforts)}}
        if later: return {"data": [row("newcomer/first-2", "Newcomer: First 2", 3), row("openai/gpt-9-nova", "OpenAI: GPT-9 Nova", 9)]}
        rows = [row("newcomer/first-1", "Newcomer: First 1", 0), row("openai/gpt-6.2-cyber", "OpenAI: GPT-6.2 Cyber", 1), row("anthropic/claude-opus-5.6", "Anthropic: Claude Opus 5.6", 2), row("anthropic/claude-sonnet-5.6", "Anthropic: Claude Sonnet 5.6 ", 3), row("anthropic/claude-sonnet-5.6:batch", "Anthropic: Claude Sonnet 5.6 (batch)", 3),
            row("~anthropic/claude-sonnet-latest", "Anthropic: Claude Sonnet Latest", 3), row("openai/gpt-6.2-sol-pro", "OpenAI: GPT-6.2 Sol Pro", 4), row("openai/gpt-6.2-sol", "OpenAI: GPT-6.2 Sol", 4), row("google/gemini-helium", "Google: Gemini Helium", 5, efforts=None), row("google/gemini-3.7-flash", "Google: Gemini 3.7 Flash", 6, end="2027-01-28"),
            row("anthropic/claude-sonnet-5.5", "Anthropic: Claude Sonnet 5.5", 9), row("mistralai/mistral-small-2603", "Mistral: Mistral Small 4", 10, efforts=("high", "none")), row("openai/gpt-chat-latest", "OpenAI: GPT Chat", 11, can=["max_tokens", "response_format"]), row("openai/gpt-image-3", "OpenAI: GPT Image 3", 12, out=("image", "text")),
            row("openrouter/free", "Free Models Router", 13), row("tiny/small-1", "Tiny: Small 1", 14, size=32000)] + [row(f"google/gemini-4-{n}", f"Google: Gemini 4 {n.title()}", 20 + i) for i, n in enumerate(("neon", "hydrogen", "carbon", "argon", "krypton", "xenon"))]
        return {"data": rows + [row(f"maker-{i}/model-{i}", f"Maker {i}: Model {i}", 40 + i) for i in range(60)]}
    if who == "grok":
        rows = [("grok-10", 500000, ["low", "high"], 9)] if later else [("latest", 131072, None, 1), ("grok-4.3", 1000000, ["none", "low", "medium", "high"], 40), ("grok-4.7", 500000, ["low", "medium", "high", "xhigh"], 5), ("grok-4.20-multi-agent-0309", 1000000, ["low", "high"], 50), ("grok-imagine-image-2.0", 1024, None, 2), ("grok-4.6", 500000, ["low", "high"], 20)]
        return {"object": "list", "data": [{"id": i, "aliases": [], "object": "model", "owned_by": "xai", "context_length": size, "created": 1797800000 - age * 100000, **({"capabilities": {"reasoning_effort": e, "default_reasoning_effort": "high"}} if e else {})} for i, size, e, age in rows]}
    if who == "groq":
        rows = [("somebody/new-9b", 262144), ("somebody/new-400b", 262144)] if later else [("whisper-large-v3", 448), ("llama-3.3-70b-versatile", 131072), ("openai/gpt-oss-20b", 131072), ("openai/gpt-oss-safeguard-20b", 131072), ("groq/compound", 131072), ("qwen/qwen3.8-27b", 131072), ("openai/gpt-oss-120b", 131072), ("meta-llama/llama-prompt-guard-2-86m", 512), ("minimaxai/minimax-m2.7", 196608)]
        return {"object": "list", "data": [{"id": i, "object": "model", "created": 1797800000, "owned_by": "somebody", "active": True, "context_window": size, "public_apps": None} for i, size in rows] + [{"id": "openai/gpt-oss-999b", "active": False, "context_window": 131072}]}
    if who == "deepseek":
        rows = [("deepseek-v9-ultra", "DeepSeek-V9-Ultra")] if later else [("deepseek-v4-pro", "DeepSeek-V4-Pro"), ("deepseek-flash", "DeepSeek-V4.1-Flash")]
        return {"object": "list", "data": [{"id": i, "object": "model", "owned_by": "deepseek", "name": n, "context_window": 1048576, "max_output_tokens": 393216, "input_modalities": ["text"], "output_modalities": ["text"], "effort": {"supported_levels": ["low", "high", "max"], "default_level": "high"}} for i, n in rows]}
    if who == "mistral": # one line for each name of a model
        rows = [(["mistral-9-0"], 1048576, 1, {}), (["mistral-tiny-1-0"], 1048576, 9, {})] if later else [(["mistral-5-flash", "mistral-5-0-flash"], 1048576, 1, {}), (["mistral-large-latest", "mistral-large-4-0", "mistral-large-4"], 1048576, 9, {}), (["mistral-small-2603", "mistral-small-latest"], 262144, 30, {}), (["labs-mistral-odd-1"], 1048576, 0, {}),
            (["zai-glm-5-4"], 1048576, 3, {}), (["mistral-medium-2508"], 131072, 60, {"deprecation": "2027-01-31T12:00:00Z"}), (["mistral-embed"], 8192, 90, {"chat": False}), (["voxtral-small-latest", "voxtral-small-2507"], 131072, 80, {}), (["mistral-ocr-4-1"], 131072, 8, {"chat": False})]
        return {"object": "list", "data": [{"id": n, "object": "model", "created": 1797800000 - age * 100000, "owned_by": "mistralai", "capabilities": {"completion_chat": more.get("chat", True), "reasoning": True}, "name": names[-1], "max_context_length": size, "aliases": [o for o in names if o != n], "deprecation": more.get("deprecation"), "type": "base"}
            for names, size, age, more in rows for n in names]}
    if who == "claude":
        rows = [("claude-verse-9", "Claude Verse 9", "verse", 1000000, True)] if later else [("claude-opus-5-6", "Claude Opus 5.6", "opus", 1000000, True), ("claude-sonnet-5-6", "Claude Sonnet 5.6", "sonnet", 1000000, True), ("claude-haiku-5-5", "Claude Haiku 5.5", "haiku", 1000000, True),
            ("claude-sonnet-5-5", "Claude Sonnet 5.5", "sonnet", 1000000, True), ("claude-opus-4-5-20251101", "Claude Opus 4.5", "opus", 200000, True), ("claude-haiku-4-5-20251001", "Claude Haiku 4.5", "haiku", 200000, False)]
        yes = lambda x: {"supported": x}
        return {"data": [{"type": "model", "id": i, "display_name": n, "line": l, "lifecycle": "deprecated" if i.endswith("1101") else "active", "created_at": "2026-12-21T00:00:00Z", "max_input_tokens": size, "max_tokens": 128000,
            "capabilities": {"structured_outputs": yes(True), "effort": {**yes(low), "low": yes(low)}}} for i, n, l, size, low in rows], "has_more": False}
    if who == "chatgpt":
        rows = "gpt-9-nova gpt-8.5-orbit text-embedding-7" if later else "gpt-6.3-astra gpt-6.2-cyber gpt-image-2.6-flare gpt-live-1.2 gpt-6.2-sol gpt-6.1-sol gpt-6.1-terra gpt-realtime-2.1-mini gpt-6-luna gpt-5.5-pro gpt-5.5 gpt-5.4-mini gpt-5.4-mini-2026-03-17 gpt-5.3-codex gpt-5.1 gpt-oss-120b chat-latest gpt-4.1 gpt-4o-mini-tts omni-moderation-latest text-embedding-3-small"
        return {"object": "list", "data": [{"id": i, "object": "model", "created": 1797800000 - n * 1000000, "owned_by": "openai", "shutdown_date": "2027-01-20" if i in ("gpt-5.1", "gpt-5.3-codex") else None} for n, i in enumerate(rows.split())], "has_more": False}
    rows = [("gemini-6-argon", "Gemini 6 Argon", 1048576), ("gemini-7-xenon", "Gemini 7 Xenon", 1048576)] if later else [("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite", 1048576), ("gemini-3.6-flash", "Gemini 3.6 Flash", 1048576), ("gemini-3.8-flash", "Gemini 3.8 Flash", 1048576), ("gemini-3.1-pro-preview", "Gemini 3.1 Pro Preview", 1048576),
        ("gemini-3.1-pro-preview-customtools", "Gemini 3.1 Pro Preview Custom Tools", 1048576), ("gemini-flash-latest", "Gemini Flash Latest", 1048576), ("gemini-4-neon", "Gemini 4 Neon", 1048576), ("gemini-helium", "Gemini Helium", 1048576), ("gemini-nano-banana-3", "Nano Banana 3", 131072), ("gemini-3.8-flash-tts", "Gemini 3.8 Flash TTS", 8192),
        ("gemini-transcribe-1", "Gemini Transcribe 1", 1048576), ("gemma-4-31b-it", "Gemma 4 31B IT", 262144), ("gemini-embedding-2", "Gemini Embedding 2", 8192), ("gemini-4-live", "Gemini 4 Live", 131072)]
    return {"models": [{"name": "models/" + i, "version": "001", "displayName": n, "inputTokenLimit": size, "outputTokenLimit": 65536, "supportedGenerationMethods": ["embedContent"] if "embed" in i else ["bidiGenerateContent"] if "live" in i else ["generateContent", "countTokens"]} for i, n, size in rows]}

# ---------- an answer, event by event ----------
def stream(who, b, play, key):
    """The events, each as (its name, what it holds). A number between them is a pause in seconds."""
    question = b["prompt"]
    reply = json.dumps({"ids": [3, 1], "answer": question if len(question) < 3000 else f"{len(question)} letters, {hashlib.sha256(question.encode()).hexdigest()}"}, ensure_ascii=False)
    pieces = [reply[i:i + 3] for i in range(0, len(reply), 3)] # three letters each, so signs like 👩‍👩‍👧 come in parts
    if play == "repeat": half = len(key) // 2; pieces = ["{\"ids\":[],\"answer\":\"the key is ", key[:half], key[half:], "\"}"]
    if play in ("cut", "short", "break", "later", "no"): pieces = pieces[:4]
    if play == "slow": pieces = [x for p in pieces[:6] for x in (p, 0.15)]
    if play in ("silent", "pings"): pieces = []
    if play == "endless": pieces = ("word " * 3000 for _ in iter(int, 1))
    if who in CHAT: yield from talk(who, b, play, pieces); return
    if who == "plan": who = "chatgpt"
    word = {"claude": lambda p: ("content_block_delta", {"type": "content_block_delta", "index": 1, "delta": {"type": "text_delta", "text": p}}),
            "chatgpt": lambda p: ("response.output_text.delta", {"type": "response.output_text.delta", "item_id": "msg_1", "output_index": 0, "content_index": 0, "delta": p, "obfuscation": "x7"}),
            "gemini": lambda p: ("step.delta", {"index": 1, "delta": {"type": "text", "text": p}, "event_type": "step.delta"})}[who]
    part = lambda status, **more: {"response": {"id": "resp_1", "status": status, "error": None, "incomplete_details": None, "instructions": "...", **more}}
    act = lambda status: {"interaction": {"id": "v1_1", "status": status, "model": b["model"]}}
    if play != "silent": yield from {
        "claude": [("message_start", {"type": "message_start", "message": {"id": "msg_1", "content": [], "stop_reason": None}}), ("content_block_start", {"type": "content_block_start", "index": 0, "content_block": {"type": "thinking", "thinking": ""}}),
                   ("content_block_delta", {"type": "content_block_delta", "index": 0, "delta": {"type": "thinking_delta", "thinking": "a thought that nobody may see"}}), ("content_block_stop", {"type": "content_block_stop", "index": 0}), ("ping", {"type": "ping"})],
        "chatgpt": [("response.created", {"type": "response.created", **part("in_progress")}), ("response.in_progress", {"type": "response.in_progress", **part("in_progress")}), ("response.reasoning_summary_text.delta", {"type": "response.reasoning_summary_text.delta", "delta": "a thought that nobody may see"})],
        "gemini": [("interaction.created", {**act("in_progress"), "event_type": "interaction.created"}), ("step.start", {"index": 0, "step": {"type": "thought"}, "event_type": "step.start"}),
                   ("step.delta", {"index": 0, "delta": {"type": "thought_summary", "content": {"type": "text", "text": "a thought that nobody may see"}}, "event_type": "step.delta"}), ("step.stop", {"index": 0, "event_type": "step.stop"})]}[who]
    yield "something.new", {"type": "something.new", "event_type": "something.new", "delta": {"later": "an event that does not exist yet"}}
    while play == "pings": yield "ping", {"type": "ping"}; yield 0.2
    if play == "silent": yield 30
    for p in pieces: yield p if isinstance(p, float) else word(p)
    if play in ("short", "break"): return
    if play == "spent": yield "response.failed", {"type": "response.failed", **part("failed", error={"code": "subscription_sharing_usage_limit_exceeded", "message": "The limit is reached."})}; return
    if play == "later": yield {"claude": ("error", trouble(who, "overloaded_error", "Overloaded")), "chatgpt": ("response.failed", {"type": "response.failed", **part("failed", error={"code": "server_error", "message": "The model failed."})}), "gemini": ("error", {**trouble(who, "api_error", "An error."), "event_type": "error"})}[who]; return
    if play == "no": yield {"claude": ("message_delta", {"type": "message_delta", "delta": {"stop_reason": "refusal"}}), "chatgpt": ("response.refusal.delta", {"type": "response.refusal.delta", "delta": "I cannot"}), "gemini": ("error", {**trouble(who, "safety", "Safety violations."), "event_type": "error"})}[who]
    end = play == "cut"
    if who == "claude": yield "content_block_stop", {"type": "content_block_stop", "index": 1}; yield "message_delta", {"type": "message_delta", "delta": {"stop_reason": "max_tokens" if end else "end_turn", "stop_sequence": None}, "usage": {"output_tokens": 9}}; yield "message_stop", {"type": "message_stop"}
    elif who == "chatgpt": yield ("response.incomplete", {"type": "response.incomplete", **part("incomplete", incomplete_details={"reason": "max_output_tokens"})}) if end else ("response.completed", {"type": "response.completed", **part("completed")})
    else: yield "interaction.completed", {**act("incomplete" if end else "completed"), "event_type": "interaction.completed"}; yield "done", None

def talk(who, b, play, pieces):
    """The same for those with chat completions. Their events have no name."""
    def one(delta, end=None, **more): return None, {"id": "c1", "object": "chat.completion.chunk", "created": 1797800000, "model": b["model"], "choices": [{"index": 0, "delta": delta, "finish_reason": end, "logprobs": None}], **more}
    thought = "a thought that nobody may see"
    if play != "silent": yield one({"role": "assistant", "content": ""}); yield one({"openrouter": {"content": "", "reasoning": thought}, "grok": {"reasoning_content": thought}, "groq": {"reasoning": thought}, "deepseek": {"content": None, "reasoning_content": thought},
        "mistral": {"content": [{"type": "thinking", "thinking": [{"type": "text", "text": thought}]}]}}[who])
    while play == "pings": yield one({"content": ""}); yield 0.2
    if play == "silent": yield 30
    for n, p in enumerate(pieces): yield p if isinstance(p, float) else one({"content": [{"type": "text", "text": p}] if who == "mistral" and n % 2 else p}, "end_turn" if who == "grok" and n % 2 else None)
    if play in ("short", "break"): return
    if play == "later":
        yield {"openrouter": one({"content": ""}, "error", error={"code": 502, "message": "Provider disconnected unexpectedly"}), "grok": (None, {"code": "The service is currently unavailable", "error": "Internal error."}), "groq": (None, {"error": {"message": "Internal Server Error", "type": "internal_server_error"}}),
               "deepseek": one({"content": ""}, "insufficient_system_resource"), "mistral": one({"content": ""}, "error")}[who]; return
    if play == "no": yield one({"refusal": "I cannot"}) if who == "grok" else one({"content": ""}, "content_filter"); return
    if play == "cut": yield one({"content": ""}, "length")
    elif who != "grok": yield one({"content": ""}, "stop"); yield one({"content": ""}, "stop", usage={"completion_tokens": 9}) # Grok ends with [DONE] alone
    yield None, None

# ---------- the sign-in of OpenAI ----------
ISSUER, USE, GOAL = "https://auth.openai.com", "chatgpt.tokens.use.direct", "https://api.openai.com/v1"
SCOPE = f"{USE} email offline_access openid profile resource.invoke"
flows, used, revoked = {}, set(), {}
web = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
class Signer:
    """A pair of keys, made anew at each start. openssl only picks the numbers."""
    def __init__(self):
        text = subprocess.run("openssl genrsa 2048 2>/dev/null | openssl rsa -noout -text 2>/dev/null", shell=True, capture_output=True, text=True).stdout
        self.n, self.d = (int(re.sub(r"[\s:]", "", re.search(name + r":\s*((?:[0-9a-f]{2}:?\s*)+)", text)[1]), 16) for name in ("modulus", "privateExponent"))
    def sign(self, data):
        mark = bytes.fromhex("3031300d060960864801650304020105000420") + hashlib.sha256(data).digest(); return pow(int.from_bytes(b"\0\1" + b"\xff" * (253 - len(mark)) + b"\0" + mark, "big"), self.d, self.n).to_bytes(256, "big")
    def public(self, kid): return {"kty": "RSA", "use": "sig", "alg": "RS256", "kid": kid, "n": web(self.n.to_bytes(256, "big")), "e": "AQAB"}
signers = []
def signer(i):
    with lock:
        while len(signers) < 2: signers.append(Signer())
    return signers[i]
def identity(play, flow):
    now = int(time.time()); head = {"alg": "none" if play == "unsigned" else "HS256" if play == "weak" else "RS256", "typ": "JWT", "kid": "nobody" if play == "unknown" else "made-up-1"}
    said = {"iss": "https://evil.example" if play == "iss" else ISSUER, "aud": {"aud": "oaiapp_somebody-else", "two": [flow["client"], "oaiapp_somebody-else"]}.get(play, flow["client"]), "sub": "user-made-up", "email": "somebody@example.com", "iat": now, "exp": now - 60 if play == "exp" else now + 3600,
        "nonce": "another" if play == "nonce" else flow["nonce"]}
    data = f"{web(json.dumps(head).encode())}.{web(json.dumps(said).encode())}"
    if play == "changed": sign = signer(0).sign(data.encode()); data = data.split(".")[0] + "." + web(json.dumps({**said, "email": "another@example.com"}).encode()); return f"{data}.{web(sign)}"
    return data + "." + ("" if play == "unsigned" else web(signer(1 if play == "signature" else 0).sign(data.encode())))

class Company(BaseHTTPRequestHandler):
    def auth(self, path, head, raw):
        """AUTH. The page where the reader says yes, the tokens, their renewal and their end."""
        place, _, query = path.partition("?"); q, sent = dict(parse_qsl(query)), dict(parse_qsl(raw.decode())); play, bad, out = q.pop("play", ""), "", (404, {}, {})
        right = lambda o, **must: "" if set(o) == set(must) and all(v is None or (re.fullmatch(v[1:], o[k]) if v[:1] == "~" else o[k] == v) for k, v in must.items()) else f"fields {sorted(k for k in set(o) | set(must) if k not in o or k not in must or not (must[k] is None or o[k] == must[k]))}"
        secret = r"~[\w-]{43}"
        if place == "api/accounts/authorize" and self.command == "GET":
            first = q.get("client_id") == "dynamic_agent_client"
            bad = right(q, client_id=None, **({"agent_name_hint": "iFind"} if first else {}), ext_agent_host_id="~urn:uuid:[0-9a-f-]{36}", response_type="code", redirect_uri=r"~http://127\.0\.0\.1:\d+/auth/callback", scope="openid profile email offline_access resource.invoke " + USE, resource=GOAL, state=secret, nonce=secret, code_challenge_method="S256", code_challenge=secret)
            if not bad:
                code = f"code-{secrets.token_hex(8)}"; flows[code] = {**q, "play": play, "client": "oaiapp_made-up" if first else q["client_id"]}
                back = {"error": "access_denied", "state": q["state"]} if play == "denied" else {"code": code, "scope": SCOPE, "state": q["state"], "iss": ISSUER, **({"client_id": "oaiapp_another" if play == "other" else "oaiapp_made-up"} if first and play != "nameless" or play == "other" else {})}
                out = (302, {}, {"Location": q["redirect_uri"] + "?" + urlencode(back)})
        elif place == "api/accounts/oauth/token" and self.command == "POST" and sent.get("grant_type") == "authorization_code":
            flow = flows.pop(sent.get("code"), None) # a code is good for one time
            bad = "no such code" if not flow else right(sent, grant_type=None, client_id=flow["client"], code=None, code_verifier=None, redirect_uri=flow["redirect_uri"], resource=GOAL) or ("" if web(hashlib.sha256(sent["code_verifier"].encode()).digest()) == flow["code_challenge"] else "the verifier")
            if bad: out = (400, {"error": "invalid_grant", "error_description": bad}, {})
            else:
                more = "-" + flow["play"][3:] if flow["play"].startswith("is-") else ""
                out = (200, {"access_token": f"plan-{KEY}{more}.1", "refresh_token": f"again-{KEY}{more}.1", "id_token": identity(flow["play"], flow), "token_type": "Bearer", "expires_in": 1 if flow["play"] == "is-hurry" else 3600, "scope": SCOPE.replace(USE, "").strip() if flow["play"] == "scope" else SCOPE, "earliest_refresh_at": int(time.time()) + 60}, {})
        elif place == "api/accounts/oauth/token" and self.command == "POST":
            bad = right(sent, grant_type="refresh_token", client_id="~oaiapp_.+", refresh_token=None, resource=GOAL); is_ours = re.fullmatch(rf"again-{re.escape(KEY)}((?:-[a-z]+)?)\.(\d+)", sent.get("refresh_token", ""))
            play = is_ours[1][1:] if is_ours else ""
            if play in ("late", "hurry"): time.sleep(1.5) # hurry: its tokens last a second, so each question renews them
            if bad or not is_ours: out = (400, {"error": "invalid_request", "error_description": bad}, {})
            elif play == "down": out = (503, {"error": "temporarily_unavailable"}, {})
            elif play == "dead" or sent["refresh_token"] in used: out = (400, {"error": "invalid_grant", "error_description": "The token is not valid."} if play == "dead" else {"error": {"code": "refresh_token_reused", "message": "Your refresh token has already been used."}}, {})
            else: used.add(sent["refresh_token"]); n = int(is_ours[2]) + 1; out = (200, {"access_token": f"plan-{KEY}{is_ours[1]}.{n}", "refresh_token": f"again-{KEY}{is_ours[1]}.{n}", "token_type": "Bearer", "expires_in": 1 if play == "hurry" else 3600, "scope": SCOPE}, {})
        elif place == "api/accounts/oauth/revoke" and self.command == "POST":
            bad = right(sent, token=rf"~again-{re.escape(KEY)}.*", token_type_hint="refresh_token", client_id="~oaiapp_.+"); token = sent.get("token", ""); revoked[token] = revoked.get(token, 0) + 1
            out = (400, {"error": "invalid_request"}, {}) if bad else (503, {}, {}) if "-stay" in token or "-once" in token and revoked[token] == 1 else (200, None, {})
        elif place == ".well-known/jwks.json" and self.command == "GET": out = (200, {"keys": [{**signer(0).public("made-up-0"), "n": web(b"\xc1" + secrets.token_bytes(255))}, signer(0).public("made-up-1")]}, {})
        else: bad = "no such place"
        hidden = {k: v for k, v in sent.items() if k not in ("refresh_token", "token")}
        note(who="openai", method=self.command, path="/" + place, head=head, bad=bad, sent={k: v if k in ("grant_type", "client_id", "resource", "token_type_hint") else "…" for k, v in sent.items()}, asked={k: v for k, v in q.items() if k in ("client_id", "agent_name_hint", "ext_agent_host_id", "redirect_uri")}, elsewhere=KEY in path + json.dumps(head) + json.dumps(hidden))
        self.reply(out[0], out[1], **out[2])

    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def reply(self, status, body, **head):
        data = b"" if body is None else json.dumps(body).encode(); self.send_response(status)
        for k, v in {"Content-Type": "application/json", "Content-Length": len(data), "Set-Cookie": "made=up; Path=/", **head}.items(): self.send_header(k, str(v))
        self.end_headers(); self.wfile.write(data)
    def do_GET(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0)); head = {k.lower(): v for k, v in self.headers.items()}
        host, _, path = self.path[1:].partition("/"); who = WHO.get(host, host)
        if host == "auth.openai.com": return self.auth(path, head, raw)
        sent = head.pop("x-goog-api-key", "") if who == "gemini" else head.pop("authorization", ""); key = sent.removeprefix("Bearer ") if who != "gemini" else sent
        if who == "chatgpt" and key.startswith("plan-"): who, key = "plan", key[5:]
        is_key = re.fullmatch(re.escape(KEY) + r"(?:-([a-z]+))?" + (r"\.(\d+)" if who == "plan" else ""), key) if who == "gemini" or sent.startswith("Bearer ") else None; play = is_key[1] or "" if is_key else ""
        body = json.loads(raw) if raw else None
        bad = "" if body is None else wrong(who, head, body) if who in WHO.values() or who == "plan" else "nobody lives here"
        note(who=who, method=self.command, host=host, path="/" + path, head=head, key=bool(is_key), elsewhere=KEY in self.path + json.dumps(head) + raw.decode(), bad=bad, body=body, order=list(re.findall(r'"(ids|answer)\\?":\{', raw.decode())))
        lists = {"claude": "v1/models?limit=1000", "gemini": "v1/models?pageSize=1000", **{w: p + "models" for w, p in CHAT.items()}}.get(who, "v1/models")
        asks = {"claude": "v1/messages", "gemini": "v1/interactions", **{w: p + "chat/completions" for w, p in CHAT.items()}}.get(who, "v1/responses")
        if who == "openrouter" and path == lists and self.command == "GET": return self.reply(200, models(who, play == "years")) # to everybody
        if who == "plan" and (play == "early" and is_key[2] == "1" or play == "never"): play = "wrong" # its hour is over before the time
        if play == "away": return self.reply(307, {}, Location=f"http://127.0.0.1:{PORT}/elsewhere/v1/taken")
        if not is_key: return self.reply(*(lambda n: (n[0], trouble(who, n[1], n[2].format(key=key), path, n[0])))(NO["wrong"].get(who, (404, "", ""))))
        if play == "unthinking" and (path == lists or "reasoning_effort" not in (body or {})): play = ""
        if play == "first": play = "closed" if body and body.get("model") == BEST[who] else "" # the best model is not for this key, the others are
        if play in NO and who in NO[play]: status, code, words = NO[play][who]; answer = trouble(who, code, words.format(key=key), path, status); return self.reply(400 if "status" in (answer.get("error") or {}) else status, answer)
        if path == lists: return self.reply(200, models(who, play == "years"))
        if self.command != "POST" or path != asks: return self.reply(404, trouble(who, "not_found_error", "no such address"))
        if bad: return self.reply(400, trouble(who, "invalid_request_error", bad))
        self.send_response(200); self.send_header("Content-Type", "text/event-stream; charset=utf-8"); self.send_header("Transfer-Encoding", "chunked"); self.end_headers()
        body["prompt"] = body["messages"][-1]["content"] if "messages" in body else body["input"][0]["content"] if who in ("chatgpt", "plan") else body["input"]
        line = "\r\n" if who == "gemini" else "\n"; self.connection.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        try:
            for event in stream(who, body, play, "plan-" + key if who == "plan" else key):
                if isinstance(event, (int, float)): time.sleep(event); continue
                data = f": a remark{line}{'event: ' + event[0] + line if event[0] else ''}data: {'[DONE]' if event[1] is None else json.dumps(event[1], ensure_ascii=who in ('chatgpt', 'grok'))}{line}{line}".encode(); size = 7 if len(data) < 5000 else len(data)
                for i in range(0, len(data), size): p = data[i:i + size]; self.wfile.write(b"%x\r\n%s\r\n" % (len(p), p)) # cut anywhere, also inside a letter
            if play == "break": self.wfile.write(b"ff\r\nhalf"); self.wfile.flush(); return self.connection.shutdown(socket.SHUT_RDWR)
            self.wfile.write(b"0\r\n\r\n")
        except OSError: note(who=who, hung_up=play); self.close_connection = True
    do_POST = do_GET

class Server(ThreadingHTTPServer):
    daemon_threads = True; request_queue_size = 128
    def handle_error(self, *a): pass # somebody hung up, as it happens at each end before its time
server = Server(("127.0.0.1", 0), Company); PORT = server.server_address[1]
print(PORT, flush=True); server.serve_forever()
