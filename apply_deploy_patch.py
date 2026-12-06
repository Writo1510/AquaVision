"""Make the backend safe and ready for public deployment. Run from your project folder:  python apply_deploy_patch.py

 - PUBLIC mode (turned on by PUBLIC_MODE=1 or by setting ADMIN_KEY): visitors can identify photos, browse species and see
   GBIF records, but their photos are NEVER saved on the server, and the observation list, map data, verify, delete and
   accuracy endpoints need your admin key (sent as the X-Admin-Key header).
 - a simple per-visitor rate limit on /api/identify (RATE_PER_MIN, default 15 per minute)
 - the backend also serves the frontend folder, so one address hosts the whole app
 - without those environment variables everything stays open, exactly as on your laptop
A backup of app/main.py goes to backup_deploy/.
"""
import shutil
from pathlib import Path

p = Path("app/main.py")
if not p.exists():
    raise SystemExit("Run this from your project folder (app/main.py not found).")
s = p.read_text(encoding="utf-8")
if "def require_admin" in s:
    raise SystemExit("app/main.py already has the deployment changes.")
Path("backup_deploy").mkdir(exist_ok=True)
shutil.copy(p, "backup_deploy/main.py")


def rep(old, new):
    global s
    if s.count(old) != 1:
        raise SystemExit(f"Could not find the expected text in app/main.py:\n{old[:70]}\nSend me your main.py and I will adapt the patch.")
    s = s.replace(old, new)


rep("import io\nimport uuid\n", "import hmac\nimport io\nimport os\nimport time\nimport uuid\n")
rep("from datetime import datetime\n", "from datetime import datetime\nfrom pathlib import Path\n")
rep("from fastapi import FastAPI, File, Form, HTTPException, UploadFile",
    "from fastapi import Depends, FastAPI, File, Form, HTTPException, Request, UploadFile")
rep('app.mount("/media", StaticFiles(directory=settings.upload_dir), name="media")\n',
    '''app.mount("/media", StaticFiles(directory=settings.upload_dir), name="media")

# ------------------------------------------------------------ public-deployment protection
ADMIN_KEY = os.getenv("ADMIN_KEY", "")
PUBLIC = os.getenv("PUBLIC_MODE", "") == "1" or bool(ADMIN_KEY)
RATE_PER_MIN = int(os.getenv("RATE_PER_MIN", "15"))
_hits: dict[str, list[float]] = {}


def is_admin(request: Request) -> bool:
    if not PUBLIC:
        return True                                   # local use: everything open
    key = request.headers.get("x-admin-key", "")
    return bool(ADMIN_KEY) and hmac.compare_digest(key.encode(), ADMIN_KEY.encode())


def require_admin(request: Request) -> None:
    if not is_admin(request):
        raise HTTPException(401, "Admin key required.")


def rate_limit(request: Request) -> None:
    ip = (request.headers.get("x-forwarded-for") or (request.client.host if request.client else "?")).split(",")[0].strip()
    now = time.time()
    recent = [t for t in _hits.get(ip, []) if now - t < 60]
    if len(recent) >= RATE_PER_MIN:
        raise HTTPException(429, "Too many requests. Please wait a minute and try again.")
    recent.append(now)
    _hits[ip] = recent
''')
rep("def health():", "def health(request: Request):")
rep('        "merged_groups": merge.GROUPS,\n    }', '        "merged_groups": merge.GROUPS,\n        "public_mode": PUBLIC,\n        "admin": PUBLIC and is_admin(request),\n    }')
rep("def identify(\n    file: UploadFile = File(...),", "def identify(\n    request: Request,\n    file: UploadFile = File(...),")
rep("    pipeline = get_pipeline()\n",
    "    pipeline = get_pipeline()\n    if PUBLIC and not is_admin(request):\n        rate_limit(request)\n        save = False                                  # visitors' photos are never stored on the server\n")
for old in ('@app.get("/api/observations")\n',
            '@app.get("/api/observations/geojson")   # must stay above /{obs_id}\n',
            '@app.get("/api/observations/{obs_id}")\n',
            '@app.delete("/api/observations/{obs_id}", status_code=204)\n',
            '@app.patch("/api/detections/{det_id}/verify")\n',
            '@app.get("/api/accuracy")\n'):
    rep(old, old.replace(")", ", dependencies=[Depends(require_admin)])", 1) if "# must" not in old else
        '@app.get("/api/observations/geojson", dependencies=[Depends(require_admin)])   # must stay above /{obs_id}\n')
s = s.rstrip("\n") + '''


# the backend also serves the frontend, so one address hosts the whole app (keep this LAST)
_frontend = Path(__file__).resolve().parent.parent / "frontend"
if _frontend.exists():
    app.mount("/", StaticFiles(directory=_frontend, html=True), name="frontend")
'''
p.write_text(s, encoding="utf-8")
print("app/main.py updated (old copy in backup_deploy/).")
print("Try it locally in public mode:  $env:ADMIN_KEY = 'choose-a-long-secret'; uvicorn app.main:app --port 8000")
