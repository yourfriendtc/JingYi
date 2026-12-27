import base64, hashlib, hmac, json, urllib.parse

HOST = "ws-api.xf-yun.com"
PATH = "/v1/private/simult_interpretation"
DATE = "Mon, 13 Dec 2021 03:37:23 GMT"

def enc(v):
    return urllib.parse.quote(v, safe="-._~")

def build(key, secret, date=DATE, host=HOST, path=PATH, service="simult_interpretation"):
    origin = f"host: {host}\ndate: {date}\nGET {path} HTTP/1.1"
    sig = base64.b64encode(hmac.new(secret.encode(), origin.encode(), hashlib.sha256).digest()).decode()
    auth_origin = f'api_key="{key}", algorithm="hmac-sha256", headers="host date request-line", signature="{sig}"'
    auth = base64.b64encode(auth_origin.encode()).decode()
    raw = f"wss://{host}{path}?authorization={enc(auth)}&date={enc(date)}&host={enc(host)}&serviceId={enc(service)}"
    return {"key": key, "secret": secret, "date": date, "signature": sig, "auth_origin": auth_origin, "authorization": auth, "raw": raw}

vectors = {
    "dummy": build("test-api-key", "test-api-secret"),
    "plus_dummy": build("test-key~", "test-api-secret"),
}
out = __file__.replace("compute_rework_vectors.py", "vectors.json")
with open(out, "w", encoding="utf-8") as f:
    json.dump(vectors, f, ensure_ascii=False, indent=2)
print(json.dumps(vectors, ensure_ascii=False, indent=2))
