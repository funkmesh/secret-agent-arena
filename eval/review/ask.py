"""One-off: send a brief to a Gemini model through the OpenAI-compatible
endpoint and save the reply. Usage: ask.py <model> <brief.md> <out dir>."""
import json, os, sys, time, urllib.request, urllib.error

model, brief, out = sys.argv[1], sys.argv[2], sys.argv[3]
body = {
    "model": model,
    "messages": [{"role": "user", "content": open(brief).read()}],
    "reasoning_effort": "high",
    "max_tokens": 60000,
}
req = urllib.request.Request(
    "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
    data=json.dumps(body).encode(),
    headers={"Content-Type": "application/json",
             "Authorization": "Bearer " + os.environ["GEMINI_API_KEY"]},
)
start = time.time()
try:
    with urllib.request.urlopen(req, timeout=1500) as r:
        data = json.load(r)
except urllib.error.HTTPError as e:
    print("HTTP", e.code, e.read().decode()[:2000])
    sys.exit(1)
choice = data["choices"][0]
text = choice["message"].get("content") or ""
meta = {"model": data.get("model"), "finish_reason": choice.get("finish_reason"),
        "usage": data.get("usage"), "seconds": round(time.time() - start)}
open(os.path.join(out, "reply.md"), "w").write(text)
open(os.path.join(out, "meta.json"), "w").write(json.dumps(meta, indent=2))
print(json.dumps(meta))
if not text.strip():
    sys.exit(1)
