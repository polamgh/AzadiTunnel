#!/usr/bin/env bash
# Extract Psiphon bundled config + embedded server entries from the public Shiro Khorshid APK.
# Git repos only ship .stub files; distributor values are embedded in release builds.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUNDLED="${ROOT}/AzadiTunnel/Resources/Bundled"
CACHE="${ROOT}/Tooling/psiphon/build/shiro-apk"
RELEASE_TAG="${SHIRO_APK_RELEASE:-v2026.10.14-2c71930}"
APK_NAME="${SHIRO_APK_NAME:-ShirOKhorshid-2026.10.14.apk}"
APK_URL="https://github.com/shirokhorshid/shirokhorshid-android/releases/download/${RELEASE_TAG}/${APK_NAME}"

mkdir -p "$CACHE" "$BUNDLED"
APK_PATH="${CACHE}/${APK_NAME}"

if [[ ! -f "$APK_PATH" ]]; then
  echo "Downloading ${APK_URL} ..."
  curl -fsSL -o "$APK_PATH" "$APK_URL"
fi

export APK_PATH BUNDLED ROOT="${ROOT}"
python3 <<'PY'
import json
import os
import re
import struct
import zipfile
from pathlib import Path

apk = Path(os.environ["APK_PATH"])
bundled = Path(os.environ["BUNDLED"])
dex = zipfile.ZipFile(apk).read("classes.dex")


def read_uleb128(data: bytes, pos: int) -> tuple[int, int]:
    result, shift = 0, 0
    while True:
        b = data[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if not (b & 0x80):
            break
        shift += 7
    return result, pos


def parse_dex_strings(data: bytes) -> list[str]:
    str_sz, str_off = struct.unpack_from("<II", data, 56)
    out: list[str] = []
    for i in range(str_sz):
        off = struct.unpack_from("<I", data, str_off + i * 4)[0]
        _, pos = read_uleb128(data, off)
        end = data.index(b"\x00", pos)
        out.append(data[pos:end].decode("utf-8", errors="replace"))
    return out


strings = parse_dex_strings(dex)
str_to_idx = {s: i for i, s in enumerate(strings)}
data_sz, data_off = struct.unpack_from("<II", dex, 104)


def nearby_const_strings(key: str, window_before: int = 16, window_after: int = 24) -> list[tuple[int, str]]:
    idx = str_to_idx.get(key)
    if idx is None:
        return []
    hits: list[tuple[int, str]] = []
    for pos in range(data_off, data_off + data_sz - 4, 2):
        if dex[pos] == 0x1A and struct.unpack_from("<H", dex, pos + 2)[0] == idx:
            for p2 in range(max(data_off, pos - window_before), min(data_off + data_sz - 4, pos + window_after), 2):
                if p2 == pos:
                    continue
                if dex[p2] == 0x1A:
                    si2 = struct.unpack_from("<H", dex, p2 + 2)[0]
                    if si2 < len(strings):
                        hits.append((p2 - pos, strings[si2]))
    return hits


def pick_after(key: str, predicate) -> str:
    candidates = [
        (delta, val)
        for delta, val in nearby_const_strings(key, window_before=0, window_after=24)
        if delta > 0 and predicate(val)
    ]
    candidates.sort(key=lambda item: item[0])
    return candidates[0][1] if candidates else ""


def pick_near(key: str, predicate) -> str:
    candidates = [
        (abs(delta), val)
        for delta, val in nearby_const_strings(key, window_before=16, window_after=24)
        if predicate(val)
    ]
    candidates.sort(key=lambda item: item[0])
    return candidates[0][1] if candidates else ""


is_hex16 = lambda s: bool(re.fullmatch(r"[0-9A-F]{16}", s))
is_b64_32b = lambda s: bool(re.fullmatch(r"[A-Za-z0-9+/]{43}=?", s))
is_rsa_pub = lambda s: s.startswith("MII") and len(s) >= 200
is_digits = lambda s: bool(re.fullmatch(r"[0-9]{1,6}", s))

propagation_id = pick_after("PropagationChannelId", is_hex16) or pick_after("PROPAGATION_CHANNEL_ID", is_hex16)
all_hex16 = sorted(set(s for s in strings if is_hex16(s)))
sponsor_id = pick_after("SponsorId", is_hex16)
if not sponsor_id:
    # SponsorId is non-final in EmbeddedValues; initialized alongside homepage/FAQ URLs.
    sponsor_candidates = [
        s for s in all_hex16
        if s != propagation_id and any(
            "psiphon" in v.lower()
            for _, v in nearby_const_strings(s, window_before=24, window_after=32)
        )
    ]
    if sponsor_candidates:
        sponsor_id = sponsor_candidates[0]

if not propagation_id or not sponsor_id:
    raise SystemExit(
        "Could not find PropagationChannelId / SponsorId in APK dex. "
        "Update extract-shiro-bundled-from-apk.sh or set SHIRO_APK_* env vars."
    )

client_version = pick_after("ClientVersion", is_digits) or "453"

hex_entries = re.findall(rb"3020302030203020[0-9a-fA-F]{400,}", dex)
seen: set[bytes] = set()
lines: list[str] = []
for raw_hex in hex_entries:
    if raw_hex in seen:
        continue
    seen.add(raw_hex)
    hex_line = raw_hex.decode("ascii")
    if hex_line.startswith("3020302030203020"):
        lines.append(hex_line)

if not lines:
    raise SystemExit("No embedded server entries found in APK dex.")

entry_sig = pick_after("ServerEntrySignaturePublicKey", is_b64_32b)
exchange_key = pick_after("ExchangeObfuscationKey", is_b64_32b)
remote_list_sig = pick_after("RemoteServerListSignaturePublicKey", is_rsa_pub)
compartment_id = pick_near(
    "InproxyClientPersonalCompartmentID",
    lambda s: is_b64_32b(s) and s not in (entry_sig, exchange_key),
)

remote_urls_raw = pick_after("RemoteServerListURLs", lambda s: s.startswith("[") and '"URL"' in s)
obf_roots_raw = pick_after("ObfuscatedServerListRootURLs", lambda s: s.startswith("[") and '"URL"' in s)
remote_urls = json.loads(remote_urls_raw) if remote_urls_raw else []
obf_roots = json.loads(obf_roots_raw) if obf_roots_raw else []

config = {
    "ClientVersion": client_version,
    "PropagationChannelId": propagation_id,
    "SponsorId": sponsor_id,
}
if compartment_id:
    config["ConduitPersonalCompartmentID"] = compartment_id

config_path = bundled / "psiphon-config.json"
entries_path = bundled / "psiphon-embedded-server-entries.txt"
local_config_path = bundled / "psiphon-config.local.json"
remote_urls_path = Path(os.environ["ROOT"]) / "Tooling/psiphon/remote-server-list-urls.json"
config_path.write_text(json.dumps(config, indent=2) + "\n", encoding="utf-8")
entries_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

local_config: dict[str, object] = {"ClientVersion": client_version}
if entry_sig:
    local_config["ServerEntrySignaturePublicKey"] = entry_sig
if exchange_key:
    local_config["ExchangeObfuscationKey"] = exchange_key
if remote_urls:
    local_config["RemoteServerListURLs"] = remote_urls
if remote_list_sig:
    local_config["RemoteServerListSignaturePublicKey"] = remote_list_sig
if obf_roots:
    local_config["ObfuscatedServerListRootURLs"] = obf_roots

if local_config.get("ServerEntrySignaturePublicKey"):
    local_config_path.write_text(json.dumps(local_config, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {local_config_path}")
    print(f"  ClientVersion={client_version}")
    print(f"  ServerEntrySignaturePublicKey={'yes' if entry_sig else 'no'}")
    print(f"  ExchangeObfuscationKey={'yes' if exchange_key else 'no'}")
    print(f"  RemoteServerListURLs={len(remote_urls)}")
    print(f"  ObfuscatedServerListRootURLs={len(obf_roots)}")
    print(f"  RemoteServerListSignaturePublicKey={'yes (' + str(len(remote_list_sig)) + ' chars)' if remote_list_sig else 'no'}")
else:
    print("WARN: Could not extract ServerEntrySignaturePublicKey — run merge-shiro-distributor-keys.sh with CI secrets")

if remote_urls:
    remote_urls_path.parent.mkdir(parents=True, exist_ok=True)
    remote_urls_path.write_text(json.dumps(remote_urls, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {remote_urls_path} ({len(remote_urls)} URLs)")

print(f"Wrote {config_path}")
print(f"  PropagationChannelId={propagation_id}")
print(f"  SponsorId={sponsor_id}")
if compartment_id:
    print(f"  ConduitPersonalCompartmentID={compartment_id}")
print(f"Wrote {entries_path} ({len(lines)} entries, {entries_path.stat().st_size} bytes)")

geo_name = "assets/GeoLite2-Country.mmdb"
with zipfile.ZipFile(apk) as zf:
    if geo_name in zf.namelist():
        geo_dest = bundled / "GeoLite2-Country.mmdb"
        geo_dest.write_bytes(zf.read(geo_name))
        print(f"Wrote {geo_dest} ({geo_dest.stat().st_size} bytes)")
    else:
        print("WARN: GeoLite2-Country.mmdb not found in APK — Conduit GeoIP disabled until present")
PY

echo "Done. Rebuild AzadiTunnel and tap Connect (or Settings → Retry bundled install)."
