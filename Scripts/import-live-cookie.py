# Saves the cookie and authUser from copied music.youtube.com requests into live-config.json
# DevTools → Network → right-click any request → Copy → Copy all as cURL, then run this
# Reads the clipboard, or a file given as the first argument; prints counts, never cookie values
# Usage, from the package root: python3 Scripts/import-live-cookie.py, then swift test
import json
import os
import re
import shlex
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CONFIG = os.path.join(ROOT, ".live-tests", "live-config.json")
NEEDED = ("SAPISID", "__Secure-1PSID", "__Secure-1PSIDTS")


def names(cookie):
    return {part.split("=", 1)[0].strip() for part in cookie.split(";") if "=" in part}


def curl_requests(text):
    """Yields (url, cookie, authUser) for every curl command in the text"""
    for chunk in re.split(r"(?m)^(?=curl\s)", text.replace("\\\r\n", " ").replace("\\\n", " ")):
        try:
            args = shlex.split(chunk.strip().rstrip(";"))
        except ValueError:
            continue
        cookie, user = "", None
        for flag, value in zip(args, args[1:]):
            if flag in ("-b", "--cookie"):
                cookie = value
            elif flag in ("-H", "--header"):
                name, _, rest = value.partition(":")
                if name.strip().lower() == "cookie":
                    cookie = rest.strip()
                elif name.strip().lower() == "x-goog-authuser" and rest.strip().isdigit():
                    user = int(rest.strip())
        url = next((arg for arg in args if arg.startswith("http")), "")
        yield url, cookie, user


def powershell_requests(text):
    """Yields (url, cookie, authUser) for every request in a Copy all as PowerShell paste"""
    for block in re.split(r"\$session\s*=\s*New-Object", text):
        url = re.search(r'-Uri\s+"([^"]+)"', block)
        pairs = re.findall(r'System\.Net\.Cookie\("([^"]*)",\s*"([^"]*)",\s*"[^"]*",\s*"([^"]*)"\)', block)
        cookie = "; ".join(f"{name}={value}" for name, value, domain in pairs if domain.endswith("youtube.com"))
        user = re.search(r'(?i)"x-goog-authuser"\s*=\s*"(\d+)"', block)
        yield (url.group(1) if url else ""), cookie, (int(user.group(1)) if user else None)


from_clipboard = len(sys.argv) < 2
if from_clipboard:
    text = subprocess.run(["pbpaste"], capture_output=True, text=True).stdout
else:
    with open(sys.argv[1]) as file:
        text = file.read()

requests = list(powershell_requests(text) if "System.Net.Cookie(" in text else curl_requests(text))
ranked = sorted(
    (r for r in requests if r[1]),
    key=lambda r: (all(n in names(r[1]) for n in NEEDED), "music.youtube.com/youtubei/" in r[0], len(names(r[1]))),
    reverse=True,
)
if not ranked:
    sys.exit("No cookies found: on music.youtube.com use Copy all as cURL, with a browse or next request in the list")
url, cookie, user = ranked[0]
missing = [n for n in NEEDED if n not in names(cookie)]
if missing:
    sys.exit(f"The cookies lack {', '.join(missing)}: copy from a tab that's signed in")
if user is None:
    user = next((r[2] for r in requests if r[2] is not None), None)

try:
    with open(CONFIG) as file:
        config = json.load(file)
    config = config if isinstance(config, dict) else {}
except (OSError, ValueError):
    config = {}
config["cookie"] = cookie
if user is not None:
    config["authUser"] = user
os.makedirs(os.path.dirname(CONFIG), exist_ok=True)
with open(CONFIG, "w") as file:
    json.dump(config, file, indent=2)
os.chmod(CONFIG, 0o600)

if from_clipboard:
    subprocess.run(["pbcopy"], input="", text=True)
print(f"Saved {len(names(cookie))} cookies, authUser {config.get('authUser', 'not set, so 0')}")
