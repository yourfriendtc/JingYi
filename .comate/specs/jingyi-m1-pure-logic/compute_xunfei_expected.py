"""Compute dummy XunfeiAuth expectations (no real credentials) and verify spec constants."""
import base64
import datetime
import hashlib
import hmac

HOST = "ws-api.xf-yun.com"
PATH = "/v1/private/simult_interpretation"
API_KEY = "test-api-key"
SECRET = "test-api-secret"


def sig(date: str, host: str = HOST, path: str = PATH) -> tuple[str, str, str]:
    request_line = f"GET {path} HTTP/1.1"
    origin = f"host: {host}\ndate: {date}\n{request_line}"
    signature = base64.b64encode(hmac.new(SECRET.encode(), origin.encode(), hashlib.sha256).digest()).decode()
    auth_origin = (
        f'api_key="{API_KEY}", algorithm="hmac-sha256", '
        f'headers="host date request-line", signature="{signature}"'
    )
    return origin, signature, base64.b64encode(auth_origin.encode()).decode()


for ts in (1639366643, 1638675443):
    dt = datetime.datetime.fromtimestamp(ts, datetime.timezone.utc)
    date = dt.strftime("%a, %d %b %Y %H:%M:%S GMT")
    origin, signature, auth = sig(date)
    print("TS", ts)
    print("DATE", date)
    print("ORIGIN", repr(origin))
    print("SIG", signature)
    print("AUTH", auth)

print("--- custom path/date ---")
origin2, sig2, auth2 = sig("Sun, 05 Dec 2021 03:37:23 GMT", path="/v1/private/other")
print("ORIGIN2", repr(origin2))
print("SIG2", sig2)
print("AUTH2", auth2)

# Verify 04/05 sample fixtures parse from v1.2
import json
from pathlib import Path

root = Path(__file__).resolve().parents[3]
sample = root / "JingYi-iPad-Framework-v1.2" / "JingYi-iPad-Framework" / "samples" / "prepared-content.sample.json"
half = root / "JingYi-iPad-Framework-v1.2" / "JingYi-iPad-Framework" / "samples" / "prepared-content.half-covered.sample.json"
for p in (sample, half):
    data = json.loads(p.read_text(encoding="utf-8"))
    print(p.name, "id=", data["id"], "items=", len(data["items"]))
