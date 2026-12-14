#!/usr/bin/env python3
"""
Public-IP-enforced radio stream bridge for Omarchy Christmas Radio.

Validates every stream URL and every HTTP redirect / playlist hop against
globally routable IP addresses at connection time (preventing DNS rebinding
and local-network SSRF), verifies the response is audio rather than a
playlist/reference document, strips ICY metadata cleanly (emitting live song
titles on stdout), pipes audio bytes into mpv with reference/network loading
disabled (--access-references=no, --demuxer=lavf, protocol_whitelist=pipe,fd),
and guarantees cleanup of the single IPC socket on exit.
"""

import http.client
import ipaddress
import os
import re
import signal
import socket
import ssl
import subprocess
import sys
import urllib.parse

MAX_REDIRECTS = 5
MAX_PLAYLIST_BYTES = 16384
CONNECT_TIMEOUT = 8
READ_TIMEOUT = 15
USER_AGENT = "OmarchyChristmasRadio/1.0"
CHUNK_SIZE = 8192

PLAYLIST_MIME_TYPES = {
    "audio/x-mpegurl",
    "audio/mpegurl",
    "application/vnd.apple.mpegurl",
    "application/x-mpegurl",
    "audio/x-scpls",
    "application/pls+xml",
    "audio/x-ms-wax",
    "video/x-ms-asf",
    "application/x-winamp-playlist",
}

ALLOWED_AUDIO_EXACT = {
    "application/ogg",
    "application/octet-stream",
    "",
}

DISALLOWED_MAGIC_PREFIXES = (
    b"#extm3u",
    b"# mpv edl",
    b"[playlist]",
    b"http://",
    b"https://",
    b"file://",
    b"<!doctype",
    b"<html",
    b"<?xml",
    b"<asx",
    b"<smil",
    b"<rss",
    b"<playlist",
    b"<xspf",
)

_mpv_proc = None
_sock_path = ""


def emit(line: str) -> None:
    try:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()
    except BrokenPipeError:
        pass


def sanitize_title(raw: str) -> str:
    clean = re.sub(r"[\x00-\x1f\x7f]+", " ", raw)
    clean = re.sub(r"\s+", " ", clean).strip()
    if len(clean) > 120:
        clean = clean[:119].rstrip() + "…"
    return clean


def is_public_ip(addr_str: str) -> bool:
    try:
        ip = ipaddress.ip_address(addr_str)
    except ValueError:
        return False
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped:
        ip = ip.ipv4_mapped
    return (
        ip.is_global
        and not ip.is_private
        and not ip.is_loopback
        and not ip.is_link_local
        and not ip.is_multicast
        and not ip.is_reserved
        and not ip.is_unspecified
    )


def resolve_public_endpoints(host: str, port: int):
    if not host:
        raise ValueError("Empty host")
    infos = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    if not infos:
        raise ValueError("Host did not resolve")
    endpoints = []
    for family, socktype, proto, _, sockaddr in infos:
        ip_str = sockaddr[0]
        if not is_public_ip(ip_str):
            raise ValueError(f"Blocked non-public address {ip_str} for host {host}")
        endpoints.append((family, socktype, proto, sockaddr))
    return endpoints


def connect_public_socket(host: str, port: int, use_tls: bool):
    endpoints = resolve_public_endpoints(host, port)
    last_err = None
    for family, socktype, proto, sockaddr in endpoints:
        sock = None
        try:
            sock = socket.socket(family, socktype, proto)
            sock.settimeout(CONNECT_TIMEOUT)
            sock.connect(sockaddr)
            if use_tls:
                ctx = ssl.create_default_context()
                sock = ctx.wrap_socket(sock, server_hostname=host)
            sock.settimeout(READ_TIMEOUT)
            return sock
        except OSError as exc:
            last_err = exc
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass
    raise OSError(f"Connection failed for {host}:{port}: {last_err}")


class _PinnedHTTPConnection(http.client.HTTPConnection):
    def __init__(self, host: str, port: int, use_tls: bool):
        super().__init__(host, port=port, timeout=CONNECT_TIMEOUT)
        self._use_tls = use_tls

    def connect(self):
        self.sock = connect_public_socket(self.host, self.port, self._use_tls)


def validate_url(raw_url: str):
    parsed = urllib.parse.urlsplit(raw_url.strip())
    scheme = parsed.scheme.lower()
    if scheme not in ("http", "https"):
        raise ValueError(f"Unsupported scheme: {scheme}")
    if parsed.username or parsed.password:
        raise ValueError("Credentials in stream URL are not allowed")
    host = parsed.hostname
    if not host:
        raise ValueError("Missing hostname")
    port = parsed.port or (443 if scheme == "https" else 80)
    if port < 1 or port > 65535:
        raise ValueError("Invalid port")
    path = parsed.path or "/"
    if parsed.query:
        path += "?" + parsed.query
    return scheme, host, port, path


def base_mime_type(content_type: str) -> str:
    return (content_type or "").split(";", 1)[0].strip().lower()


def is_allowed_audio_mime(mime: str) -> bool:
    if mime in PLAYLIST_MIME_TYPES:
        return False
    if mime in ALLOWED_AUDIO_EXACT:
        return True
    return mime.startswith("audio/")


def looks_like_playlist_or_markup(chunk: bytes) -> bool:
    head = chunk.lstrip(b" \t\r\n\xef\xbb\xbf")[:64].lower()
    for prefix in DISALLOWED_MAGIC_PREFIXES:
        if head.startswith(prefix):
            return True
    return False


def extract_playlist_url(content_type: str, path: str, body_bytes: bytes) -> str:
    text = body_bytes.decode("utf-8", errors="ignore")
    ct = base_mime_type(content_type)
    low_path = path.lower().split("?", 1)[0]
    if "scpls" in ct or low_path.endswith(".pls"):
        for line in text.splitlines():
            m = re.match(r"^\s*File\d+\s*=\s*(https?://\S+)\s*$", line, re.I)
            if m:
                return m.group(1)
    if "mpegurl" in ct or "m3u" in ct or low_path.endswith(".m3u") or low_path.endswith(".m3u8"):
        if "#EXT-X-STREAM-INF" in text or ("#EXTINF" in text and ".ts" in text):
            raise ValueError("HLS playlists are not supported by direct bridge")
        for line in text.splitlines():
            line = line.strip()
            if line and not line.startswith("#") and re.match(r"^https?://", line, re.I):
                return line
    return ""


def open_validated_stream(url: str):
    current_url = url
    for _ in range(MAX_REDIRECTS + 1):
        scheme, host, port, path = validate_url(current_url)
        conn = _PinnedHTTPConnection(host, port, scheme == "https")
        headers = {
            "Host": host if (port in (80, 443)) else f"{host}:{port}",
            "User-Agent": USER_AGENT,
            "Accept": "audio/*, application/ogg;q=0.9, */*;q=0.1",
            "Icy-MetaData": "1",
            "Connection": "close",
        }
        conn.request("GET", path, headers=headers)
        resp = conn.getresponse()

        if resp.status in (301, 302, 303, 307, 308):
            location = resp.getheader("Location")
            conn.close()
            if not location:
                raise ValueError("Redirect without Location header")
            current_url = urllib.parse.urljoin(current_url, location.strip())
            continue

        if resp.status != 200:
            status = resp.status
            conn.close()
            raise ValueError(f"HTTP {status}")

        mime = base_mime_type(resp.getheader("Content-Type") or "")
        low_path = path.lower().split("?", 1)[0]
        is_playlist = (
            mime in PLAYLIST_MIME_TYPES
            or low_path.endswith(".pls")
            or low_path.endswith(".m3u")
        )
        if is_playlist:
            body = resp.read(MAX_PLAYLIST_BYTES)
            conn.close()
            next_url = extract_playlist_url(mime, path, body)
            if not next_url:
                raise ValueError("No playable URL in playlist")
            current_url = next_url
            continue

        if not is_allowed_audio_mime(mime):
            conn.close()
            raise ValueError(f"Unsupported non-audio Content-Type: {mime}")

        return conn, resp

    raise ValueError("Too many redirects")


def parse_icy_title(meta_bytes: bytes) -> str:
    text = meta_bytes.rstrip(b"\x00").decode("utf-8", errors="ignore")
    m = re.search(r"StreamTitle='([^']*)'", text)
    if not m:
        return ""
    return sanitize_title(m.group(1))


def build_mpv_command(sock_path: str, volume: int, muted: str, ao_override: str = ""):
    # Disable external references, playlists, autoloaded files, scripts, ytdl,
    # and restrict libavformat protocols strictly to pipe/fd so mpv cannot make
    # any outbound network or filesystem reference requests on its own.
    cmd = [
        "mpv",
        "--no-video",
        "--no-config",
        "--ytdl=no",
        "--access-references=no",
        "--autoload-files=no",
        "--load-scripts=no",
        "--load-unsafe-playlists=no",
        "--demuxer=lavf",
        '--demuxer-lavf-o=protocol_whitelist="pipe,fd"',
        "--really-quiet",
        "--idle=no",
        f"--volume={volume}",
        f"--mute={muted}",
        f"--input-ipc-server={sock_path}",
    ]
    if ao_override:
        cmd.append(f"--ao={ao_override}")
    cmd.append("-")
    return cmd


def cleanup(*_args) -> None:
    global _mpv_proc
    if _mpv_proc is not None:
        if _mpv_proc.stdin is not None:
            try:
                _mpv_proc.stdin.close()
            except Exception:
                pass
        try:
            _mpv_proc.terminate()
            _mpv_proc.wait(timeout=2)
        except Exception:
            try:
                _mpv_proc.kill()
            except Exception:
                pass
        _mpv_proc = None
    if _sock_path:
        try:
            os.unlink(_sock_path)
        except FileNotFoundError:
            pass
        except OSError:
            pass


def handle_signal(signum, _frame):
    cleanup()
    sys.exit(0)


def main() -> int:
    global _mpv_proc, _sock_path
    if len(sys.argv) < 5:
        emit("ERROR:Usage: stream_bridge.py <url> <ipc-socket> <volume> <muted:yes|no>")
        return 2

    url = sys.argv[1]
    _sock_path = sys.argv[2]
    try:
        volume = max(0, min(100, int(float(sys.argv[3]))))
    except ValueError:
        volume = 75
    muted = "yes" if sys.argv[4].lower() in ("yes", "true", "1") else "no"
    ao_override = sys.argv[5] if len(sys.argv) > 5 else ""

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    # Remove any stale socket before launching mpv
    try:
        os.unlink(_sock_path)
    except FileNotFoundError:
        pass
    except OSError:
        pass

    conn = None
    try:
        conn, resp = open_validated_stream(url)
        meta_int_raw = resp.getheader("icy-metaint") or resp.getheader("Icy-MetaInt") or "0"
        try:
            meta_int = max(0, int(meta_int_raw))
        except ValueError:
            meta_int = 0

        # Sniff initial bytes before launching mpv so unrecognized playlist/markup
        # payloads served with a misleading audio Content-Type are rejected upfront.
        first_read_len = min(CHUNK_SIZE, meta_int) if meta_int > 0 else CHUNK_SIZE
        first_chunk = resp.read(first_read_len)
        if not first_chunk:
            return 1
        if looks_like_playlist_or_markup(first_chunk):
            raise ValueError("Rejected playlist or markup payload")

        mpv_cmd = build_mpv_command(_sock_path, volume, muted, ao_override)
        _mpv_proc = subprocess.Popen(
            mpv_cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        last_title = ""
        announced_playing = False
        bytes_until_meta = meta_int

        chunk = first_chunk
        while True:
            if _mpv_proc.poll() is not None:
                return _mpv_proc.returncode

            if chunk is None:
                to_read = min(CHUNK_SIZE, bytes_until_meta) if meta_int > 0 else CHUNK_SIZE
                chunk = resp.read(to_read)
                if not chunk:
                    return 1

            _mpv_proc.stdin.write(chunk)
            _mpv_proc.stdin.flush()
            if not announced_playing:
                announced_playing = True
                emit("STATUS:PLAYING")

            if meta_int > 0:
                bytes_until_meta -= len(chunk)
                if bytes_until_meta == 0:
                    len_byte = resp.read(1)
                    if not len_byte:
                        return 1
                    meta_len = len_byte[0] * 16
                    if meta_len > 0:
                        meta_buf = b""
                        while len(meta_buf) < meta_len:
                            part = resp.read(meta_len - len(meta_buf))
                            if not part:
                                return 1
                            meta_buf += part
                        title = parse_icy_title(meta_buf)
                        if title and title != last_title:
                            last_title = title
                            emit("TITLE:" + title)
                    bytes_until_meta = meta_int

            chunk = None
    except BrokenPipeError:
        if _mpv_proc is not None and _mpv_proc.poll() == 0:
            return 0
        return 1
    except Exception as exc:
        emit("ERROR:" + sanitize_title(str(exc)))
        return 1
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass
        cleanup()


if __name__ == "__main__":
    sys.exit(main())
