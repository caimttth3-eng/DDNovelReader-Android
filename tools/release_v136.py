# -*- coding: utf-8 -*-
"""发布 v1.3.6：建 Release + 上传 3 APK + 1 IPA。"""
import io, os, sys
import requests

OWNER, REPO = "caimttth3-eng", "DDNovelReader-Android"
API = "https://api.github.com"
UPLOAD = "https://uploads.github.com"
PROXIES = {"http": "http://127.0.0.1:1001", "https": "http://127.0.0.1:1001"}
TOKEN_FILE = r"C:\Users\lyuga\Doubao\chats\2026-08-27\new-chat-1\_gh_token.txt"
ROOT = r"C:\Users\lyuga\Doubao\chats\2026-09-01\new-chat\duoduo_langdu"
TAG = "v1.3.6"
SHA = "94df4e7f7e6a92ff953d5bb9e2e2021ca667c897"
NAME = "多多朗读 v1.3.6 · Android + iOS"
BODY = """安卓（3 个 APK，按机型选择）：
- `DDNovelReader_v1.3.6_arm64-v8a.apk` —— 绝大多数手机
- `DDNovelReader_v1.3.6_armeabi-v7a.apk` —— 老机型 / 32 位
- `DDNovelReader_v1.3.6_x86_64.apk` —— 模拟器

iOS 未签名 IPA（需自签后安装）：
- `DDNovelReader_v1.3.6_unsigned.ipa`

---

- 更新提示：跳过某个版本后就真的不再提醒，只有出了更高版本才再问一次
- 缓存管理：按书名显示占用，点开看明细，一键清掉；清理时按钮转圈，清完自动刷新
- 全本缓存：下载路数与在线缓存路数可自己设，行尾小感叹号点开有建议
- iOS 本地语音：可以选到 Siri 的声音，「仅显示优化音质」默认打开并记住上次选择"""

FILES = [
    (os.path.join(ROOT, "releases", "android", "DDNovelReader_v1.3.6_arm64-v8a.apk"), "DDNovelReader_v1.3.6_arm64-v8a.apk"),
    (os.path.join(ROOT, "releases", "android", "DDNovelReader_v1.3.6_armeabi-v7a.apk"), "DDNovelReader_v1.3.6_armeabi-v7a.apk"),
    (os.path.join(ROOT, "releases", "android", "DDNovelReader_v1.3.6_x86_64.apk"), "DDNovelReader_v1.3.6_x86_64.apk"),
    (os.path.join(ROOT, "releases", "ios", "DDNovelReader_v1.3.6_unsigned.ipa"), "DDNovelReader_v1.3.6_unsigned.ipa"),
]


def headers():
    tok = io.open(TOKEN_FILE, encoding="utf-8").read().strip()
    return {"Authorization": "token " + tok, "User-Agent": "dd-release", "Accept": "application/vnd.github+json"}


def create():
    payload = {"tag_name": TAG, "target_commitish": SHA, "name": NAME, "body": BODY,
               "draft": False, "prerelease": False}
    r = requests.post(API + "/repos/%s/%s/releases" % (OWNER, REPO), headers=headers(),
                      json=payload, proxies=PROXIES, timeout=60)
    if r.status_code >= 300:
        print("create failed", r.status_code, r.text[:400])
        sys.exit(1)
    d = r.json()
    print("release id", d["id"], "tag", d["tag_name"], "url", d["upload_url"].split("{")[0])
    return d


def upload(release_id):
    for path, name in FILES:
        if not os.path.exists(path):
            print("missing", path)
            sys.exit(1)
        size = os.path.getsize(path)
        url = UPLOAD + "/repos/%s/%s/releases/%s/assets?name=%s" % (OWNER, REPO, release_id, name)
        with io.open(path, "rb") as fh:
            r = requests.post(url, headers=dict(headers(), **{"Content-Type": "application/octet-stream"}),
                              data=fh, proxies=PROXIES, timeout=600)
        if r.status_code >= 300:
            print("upload failed", name, r.status_code, r.text[:300])
            sys.exit(1)
        a = r.json()
        print("uploaded", a["name"], a["state"], a["size"], "local", size)


def verify():
    r = requests.get(API + "/repos/%s/%s/releases/tags/%s" % (OWNER, REPO, TAG), headers=headers(), proxies=PROXIES, timeout=40)
    d = r.json()
    print("VERIFY tag=%s name=%s draft=%s" % (d["tag_name"], d["name"], d["draft"]))
    for a in d["assets"]:
        print("  ", a["name"], a["state"], a["size"])


if __name__ == "__main__":
    rel = create()
    upload(rel["id"])
    verify()
