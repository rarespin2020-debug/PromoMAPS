#!/usr/bin/env python3
"""Jarvis Alert Bridge for PromoMap — Free ntfy Urgent Ring + Jarvis Audio, plus optional Twilio."""

from __future__ import annotations

import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from xml.sax.saxutils import escape as xml_escape

DEFAULT_WHATSAPP_FROM = "whatsapp:+14155238886"
JARVIS_VOICE = "Google.en-GB-Neural2-B"


def load_env_file(path: Path) -> None:
    if not path.is_file():
        return
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = value


def generate_jarvis_audio(text: str, out_path: Path) -> bool:
    """Generate a British Jarvis-style M4A voice clip on macOS using Daniel."""
    if sys.platform != "darwin":
        return False
    res = subprocess.run(
        ["say", "-v", "Daniel", "-o", str(out_path), "--data-format=aac", text],
        check=False,
        capture_output=True,
    )
    return res.returncode == 0 and out_path.is_file() and out_path.stat().st_size > 0


def speak_on_mac(text: str) -> None:
    if sys.platform == "darwin":
        subprocess.run(["say", "-v", "Daniel", text], check=False)


def ascii_header(text: str) -> str:
    """Sanitize header values to safe ASCII/latin-1 for Python http.client."""
    cleaned = (
        text.replace("—", "-")
        .replace("–", "-")
        .replace("ă", "a").replace("Ă", "A")
        .replace("â", "a").replace("Â", "A")
        .replace("î", "i").replace("Î", "I")
        .replace("ș", "s").replace("Ș", "S")
        .replace("ț", "t").replace("Ț", "T")
    )
    return cleaned.encode("ascii", errors="ignore").decode("ascii")


def send_ntfy_jarvis(
    topic: str,
    title: str,
    message: str,
    spoken_text: str,
    ring_count: int = 3,
    ring_interval: int = 8,
    server: str = "https://ntfy.sh",
) -> None:
    """Send max-priority urgent ntfy rings + a playable Jarvis voice attachment."""
    base_url = f"{server.rstrip('/')}/{urllib.parse.quote(topic.strip())}"
    safe_title = ascii_header(title)
    safe_msg = ascii_header(message)

    # 1. First ring: attach the playable Jarvis M4A voice clip if on macOS
    with tempfile.TemporaryDirectory() as tmpdir:
        audio_path = Path(tmpdir) / "jarvis-briefing.m4a"
        has_audio = generate_jarvis_audio(spoken_text, audio_path)

        if has_audio:
            req = urllib.request.Request(
                base_url,
                data=audio_path.read_bytes(),
                method="PUT",
                headers={
                    "Title": safe_title,
                    "Priority": "urgent",
                    "Tags": "rotating_light,telephone_receiver,robot",
                    "Filename": "jarvis-briefing.m4a",
                    "Message": safe_msg,
                    "Actions": "view, Open Gmail, https://mail.google.com/mail/u/0/#inbox",
                },
            )
            with urllib.request.urlopen(req, timeout=20) as resp:
                resp.read()
            print(f"ntfy ring 1/{ring_count} sent with Jarvis voice clip to topic '{topic}'.")
        else:
            req = urllib.request.Request(
                base_url,
                data=message.encode("utf-8"),
                method="POST",
                headers={
                    "Title": safe_title,
                    "Priority": "urgent",
                    "Tags": "rotating_light,telephone_receiver,robot",
                    "Actions": "view, Open Gmail, https://mail.google.com/mail/u/0/#inbox",
                },
            )
            with urllib.request.urlopen(req, timeout=20) as resp:
                resp.read()
            print(f"ntfy ring 1/{ring_count} sent to topic '{topic}'.")

    # 2. Follow-up urgent rings (like Jarvis calling until you pick up)
    for ring in range(2, max(1, ring_count) + 1):
        time.sleep(ring_interval)
        follow_req = urllib.request.Request(
            base_url,
            data=f"Sir, still waiting for you to check your inbox. ({message})".encode("utf-8"),
            method="POST",
            headers={
                "Title": ascii_header(f"JARVIS CALLING ({ring}/{ring_count}) - {title}"),
                "Priority": "urgent",
                "Tags": "telephone_receiver,rotating_light",
                "Actions": "view, Open Gmail, https://mail.google.com/mail/u/0/#inbox",
            },
        )
        with urllib.request.urlopen(follow_req, timeout=20) as resp:
            resp.read()
        print(f"ntfy ring {ring}/{ring_count} sent to topic '{topic}'.")


def twilio_post(account_sid: str, auth_token: str, endpoint: str, data: dict[str, str]) -> dict:
    url = f"https://api.twilio.com/2010-04-01/Accounts/{account_sid}/{endpoint}"
    encoded = urllib.parse.urlencode(data).encode("utf-8")
    creds = base64.b64encode(f"{account_sid}:{auth_token}".encode("utf-8")).decode("ascii")
    req = urllib.request.Request(
        url,
        data=encoded,
        headers={
            "Authorization": f"Basic {creds}",
            "Content-Type": "application/x-www-form-urlencoded",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"Twilio API error ({exc.code}): {body}") from exc


def send_whatsapp(sid: str, token: str, wa_from: str, to_phone: str, body: str) -> dict:
    wa_to = to_phone if to_phone.startswith("whatsapp:") else f"whatsapp:{to_phone}"
    wa_src = wa_from if wa_from.startswith("whatsapp:") else f"whatsapp:{wa_from}"
    return twilio_post(sid, token, "Messages.json", {
        "From": wa_src,
        "To": wa_to,
        "Body": body,
    })


def place_jarvis_call(sid: str, token: str, voice_from: str, to_phone: str, spoken_text: str) -> dict:
    twiml = (
        '<?xml version="1.0" encoding="UTF-8"?>'
        "<Response>"
        '<Pause length="1"/>'
        f'<Say voice="{JARVIS_VOICE}" language="en-GB">{xml_escape(spoken_text)}</Say>'
        '<Pause length="1"/>'
        f'<Say voice="{JARVIS_VOICE}" language="en-GB">'
        "I have also sent the full details to your WhatsApp, sir. Standing by."
        "</Say>"
        "</Response>"
    )
    return twilio_post(sid, token, "Calls.json", {
        "From": voice_from,
        "To": to_phone,
        "Twiml": twiml,
    })


def main() -> int:
    parser = argparse.ArgumentParser(description="Jarvis urgent phone alert (ntfy + optional Twilio).")
    parser.add_argument("--sender", default="PromoMap Press Monitor", help="Who sent the email")
    parser.add_argument("--subject", default="New reply received", help="Email subject")
    parser.add_argument("--summary", default="A Satu Mare newsroom has replied to your PromoMap email.", help="Short summary")
    parser.add_argument("--ntfy-topic", default="", help="ntfy topic name (overrides NTFY_TOPIC in .env.jarvis)")
    parser.add_argument("--ring-count", type=int, default=3, help="How many urgent ntfy rings to send (default: 3)")
    parser.add_argument("--ring-interval", type=int, default=8, help="Seconds between rings (default: 8)")
    parser.add_argument("--test", action="store_true", help="Send a Jarvis test ring right now")
    parser.add_argument("--mac-voice", action="store_true", help="Also speak via macOS Daniel voice")
    parser.add_argument("--env-file", default=".env.jarvis", help="Path to config file")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    load_env_file(repo_root / args.env_file)

    if args.test:
        title = "JARVIS ONLINE - Incoming Call"
        spoken = (
            "Good evening, sir. Jarvis online. "
            "Your PromoMap Satu Mare press monitor is active and watching your inbox. "
            "I will ring your phone immediately when any newsroom replies."
        )
        msg = spoken
    else:
        title = f"JARVIS CALLING - Reply from {args.sender}"
        spoken = (
            f"Sir, Jarvis here. You have an urgent PromoMap reply from {args.sender}. "
            f"Subject: {args.subject}. {args.summary}"
        )
        msg = spoken

    if args.mac_voice:
        speak_on_mac(spoken)

    ntfy_topic = args.ntfy_topic.strip() or os.environ.get("NTFY_TOPIC", "").strip()
    sent_any = False

    if ntfy_topic:
        send_ntfy_jarvis(
            topic=ntfy_topic,
            title=title,
            message=msg,
            spoken_text=spoken,
            ring_count=args.ring_count,
            ring_interval=args.ring_interval,
        )
        sent_any = True

    sid = os.environ.get("TWILIO_ACCOUNT_SID", "").strip()
    token = os.environ.get("TWILIO_AUTH_TOKEN", "").strip()
    voice_from = os.environ.get("TWILIO_VOICE_FROM", "").strip()
    wa_from = os.environ.get("TWILIO_WHATSAPP_FROM", DEFAULT_WHATSAPP_FROM).strip()
    my_phone = os.environ.get("MY_PHONE_NUMBER", "").strip()

    if sid and not sid.startswith("ACxxxx") and token and not token.startswith("xxxx") and my_phone and not my_phone.endswith("xxxx"):
        wa_res = send_whatsapp(sid, token, wa_from, my_phone, f"🚨 *{title}*\n{msg}")
        print(f"WhatsApp sent! SID={wa_res.get('sid')}")
        if voice_from and not voice_from.endswith("xxxx"):
            call_res = place_jarvis_call(sid, token, voice_from, my_phone, spoken)
            print(f"Jarvis call placed! SID={call_res.get('sid')}")
        sent_any = True

    if not sent_any:
        print("Set NTFY_TOPIC (or Twilio credentials) in .env.jarvis first.", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
