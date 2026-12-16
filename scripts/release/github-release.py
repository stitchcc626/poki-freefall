#!/usr/bin/env python3
"""Publish PokiFreeFall release assets to the project's GitHub repository.

Token: GITHUB_TOKEN env var, else ~/.dsh/github-ios.json ({"token": "..."}).
No token is ever printed. Only the standard library is used.
"""
import argparse, hashlib, json, os, sys, urllib.error, urllib.parse, urllib.request

API = "https://api.github.com"
UPLOADS = "https://uploads.github.com"

def token():
    value = os.environ.get("GITHUB_TOKEN", "").strip()
    if value:
        return value
    path = os.path.join(os.path.expanduser("~"), ".dsh", "github-ios.json")
    try:
        with open(path, encoding="utf-8") as f:
            value = (json.load(f).get("token") or "").strip()
    except OSError as exc:
        sys.exit("No GITHUB_TOKEN and could not read ~/.dsh/github-ios.json: %s" % exc)
    if not value:
        sys.exit("No GitHub token found in GITHUB_TOKEN or ~/.dsh/github-ios.json")
    return value

TOKEN = token()

def call(method, url, data=None, content_type="application/json", raw=False, ok=(200, 201, 204)):
    body = data if raw else (None if data is None else json.dumps(data).encode("utf-8"))
    req = urllib.request.Request(url, data=body, method=method)
    req.add_header("Authorization", "Bearer " + TOKEN)
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("X-GitHub-Api-Version", "2022-11-28")
    req.add_header("User-Agent", "PokiFreeFall-release-tool")
    if body is not None:
        req.add_header("Content-Type", content_type)
    try:
        with urllib.request.urlopen(req, timeout=600) as res:
            payload = res.read()
            if res.status not in ok:
                sys.exit("GitHub returned HTTP %s for %s %s" % (res.status, method, url))
            return json.loads(payload.decode("utf-8")) if payload else None
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", "replace")
        sys.exit("GitHub HTTP %s for %s %s: %s" % (exc.code, method, url, detail[:500]))

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def make_public(owner, repo):
    info = call("PATCH", "%s/repos/%s/%s" % (API, owner, repo), {"private": False})
    print("REPO_VISIBILITY private=%s html_url=%s" % (info.get("private"), info.get("html_url")))

def ensure_release(owner, repo, tag, title, notes_file, prerelease):
    slug = "%s/%s" % (owner, repo)
    if not title:
        title = tag
    body = open(notes_file, encoding="utf-8").read() if notes_file else ""
    release = None
    try:
        release = call("GET", "%s/repos/%s/releases/tags/%s" % (API, slug, tag))
    except SystemExit:
        release = None
    if release is None:
        release = call("POST", "%s/repos/%s/releases" % (API, slug), {
            "tag_name": tag, "target_commitish": "main", "name": title, "body": body,
            "draft": False, "prerelease": bool(prerelease),
        })
        print("RELEASE_CREATED id=%s tag=%s" % (release["id"], release["tag_name"]))
    else:
        release = call("PATCH", "%s/repos/%s/releases/%s" % (API, slug, release["id"]), {
            "name": title, "body": body, "prerelease": bool(prerelease),
        })
        print("RELEASE_UPDATED id=%s tag=%s" % (release["id"], release["tag_name"]))
    return release

def upload_asset(owner, repo, release_id, path):
    name = os.path.basename(path)
    url = "%s/repos/%s/%s/releases/%s/assets?name=%s" % (
        UPLOADS, owner, repo, release_id, urllib.parse.quote(name))
    with open(path, "rb") as f:
        data = f.read()
    asset = call("POST", url, data, "application/octet-stream", raw=True)
    print("ASSET_UPLOADED name=%s size=%s id=%s" % (asset["name"], asset["size"], asset["id"]))

def make_sums(assets):
    lines = []
    for path in assets:
        lines.append("%s  %s" % (sha256_file(path), os.path.basename(path)))
    return "\n".join(lines) + "\n"

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["make-public", "publish"])
    parser.add_argument("--owner", default="stitchcc626")
    parser.add_argument("--repo", default="poki-freefall")
    parser.add_argument("--tag")
    parser.add_argument("--title")
    parser.add_argument("--notes-file")
    parser.add_argument("--prerelease", action="store_true")
    parser.add_argument("--asset", action="append", default=[])
    parser.add_argument("--sums", help="write SHA256SUMS (for the listed assets) to this path")
    args = parser.parse_args()
    if args.command == "make-public":
        make_public(args.owner, args.repo)
        return
    if not args.tag or not args.asset:
        sys.exit("publish needs --tag and at least one --asset")
    assets = list(args.asset)
    if args.sums:
        with open(args.sums, "w", encoding="utf-8", newline="\n") as f:
            f.write(make_sums(assets))
        assets.append(args.sums)
    release = ensure_release(args.owner, args.repo, args.tag, args.title, args.notes_file, args.prerelease)
    existing = {a["name"]: a["id"] for a in release.get("assets", [])}
    for path in assets:
        name = os.path.basename(path)
        if name in existing:
            call("DELETE", "%s/repos/%s/%s/releases/assets/%s" % (API, args.owner, args.repo, existing[name]))
            print("ASSET_REMOVED name=%s" % name)
        upload_asset(args.owner, args.repo, release["id"], path)
    final = call("GET", "%s/repos/%s/%s/releases/tags/%s" % (API, args.owner, args.repo, args.tag))
    print("RELEASE_READY tag=%s draft=%s prerelease=%s assets=%s url=%s" % (
        final["tag_name"], final.get("draft"), final.get("prerelease"),
        ",".join(sorted(a["name"] for a in final.get("assets", []))), final.get("html_url")))

if __name__ == "__main__":
    main()
