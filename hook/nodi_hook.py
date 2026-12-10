#!/usr/bin/python3
"""Nodi 훅: Claude Code PermissionRequest 훅.
요청을 내 컴퓨터 안(127.0.0.1)의 Nodi 앱에 넘기고, 사용자가 누른 답만 돌려준다.
앱이 없거나, 연결이 안 되거나, 시간이 지나면 아무것도 출력하지 않는다
→ Claude Code가 원래 터미널 질문을 띄운다. 자동 허용은 하지 않는다.
터미널에서 먼저 답하면(대화 기록에 도구 결과가 새로 생김) 연결을 끊어 말풍선을 거둔다.
앱과는 나만 읽는 번호표 파일로 서로를 확인한다. 번호표는 보내지 않고 서명(HMAC)만 주고받으며,
번호표가 없거나 답의 서명이 틀리면 결정하지 않는다.
"""
import hashlib
import hmac
import json
import os
import select
import socket
import stat
import sys
import time

PORT = 47821
WAIT_SECONDS = 120


def read_secret():
    """Nodi가 켜질 때 만든 번호표(이 파일 옆의 token). 나만 읽는 파일이 아니면 쓰지 않는다."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "token")
    try:
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
            info = os.fstat(f.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
                return None
            key = f.read(256).strip()
        return key if len(key) >= 64 else None
    except OSError:
        return None


def sign(key, *parts):
    return hmac.new(key, b"\n".join(parts), hashlib.sha256).hexdigest()


def signed_request(key, kind, body):
    """요청 글과 그 서명. 매번 다른 값(nonce)을 섞어 지난 답을 다시 쓸 수 없게 한다."""
    nonce = os.urandom(16).hex()
    proof = sign(key, kind.encode(), nonce.encode(), body)
    head = ("POST /%s HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n"
            "X-Nodi-Nonce: %s\r\nX-Nodi-Proof: %s\r\n"
            "Content-Length: %d\r\nConnection: close\r\n\r\n" % (kind, nonce, proof, len(body))).encode()
    return head + body, proof


def file_size(path):
    try:
        return os.path.getsize(path) if path else None
    except OSError:
        return None


def answered_elsewhere(path, start):
    """대화 기록에 시작 이후 도구 결과가 생겼으면 다른 곳(터미널)에서 답한 것."""
    if not path or start is None:
        return False
    try:
        with open(path, "rb") as f:
            f.seek(start)
            return b'"tool_result"' in f.read()
    except OSError:
        return False


def done():
    """Stop 훅: Claude가 일을 끝냈다고 캐릭터에게만 알린다. 어떤 결정도 하지 않는다."""
    try:
        data = json.load(sys.stdin)
        key = read_secret()
        if not key:
            return
        body = json.dumps({"cwd": data.get("cwd", "")}).encode("utf-8")
        s = socket.create_connection(("127.0.0.1", PORT), timeout=2)
        s.sendall(signed_request(key, "done", body)[0])
        s.settimeout(2)
        s.recv(256)
        s.close()
    except Exception:
        pass


def ask_app(payload, transcript):
    """번호표 서명이 맞는 답만 돌려준다. 그 밖에는 모두 None(결정 없음)."""
    key = read_secret()
    if not key:
        return None
    start = file_size(transcript)
    s = socket.create_connection(("127.0.0.1", PORT), timeout=3)
    request, request_proof = signed_request(key, "ask", payload)
    s.sendall(request)
    buf = b""
    deadline = time.time() + WAIT_SECONDS
    try:
        while time.time() < deadline:
            ready, _, _ = select.select([s], [], [], 0.5)
            if ready:
                chunk = s.recv(65536)
                if not chunk:
                    break
                buf += chunk
                continue
            if answered_elsewhere(transcript, start):
                return None            # 연결을 끊고 끝 → 앱이 말풍선을 거둔다
    finally:
        s.close()
    if b"\r\n\r\n" not in buf:
        return None
    reply = json.loads(buf.split(b"\r\n\r\n", 1)[1].decode("utf-8"))
    expected = sign(key, b"reply", request_proof.encode(),
                    reply.get("decision", "").encode("utf-8"), reply.get("message", "").encode("utf-8"))
    if not hmac.compare_digest(str(reply.get("proof", "")).encode("utf-8"), expected.encode()):
        return None
    return reply


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "done":
        return done()
    try:
        data = json.load(sys.stdin)
        payload = json.dumps({
            "cwd": data.get("cwd", ""),
            "tool": data.get("tool_name", ""),
            "input": data.get("tool_input", {}),
            "suggestions": data.get("permission_suggestions", []),
        }).encode("utf-8")
        reply = ask_app(payload, data.get("transcript_path"))
    except Exception:
        return  # 어떤 문제든: 결정하지 않음
    if not reply:
        return
    decision = reply.get("decision")
    memo = reply.get("message", "")

    if decision == "allow":
        out = {"behavior": "allow"}
    elif decision == "always":
        # 사용자가 직접 "항상 허용"을 누른 경우만. Claude Code가 제안한 범위를 그대로 돌려준다
        out = {"behavior": "allow"}
        if data.get("permission_suggestions"):
            out["updatedPermissions"] = data["permission_suggestions"]
    elif decision == "deny":
        msg = "Nodi에서 사용자가 거부했습니다."
        if memo:
            msg += " 사용자 메모: " + memo
        out = {"behavior": "deny", "message": msg}
    else:
        return
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PermissionRequest", "decision": out}}))


if __name__ == "__main__":
    main()
