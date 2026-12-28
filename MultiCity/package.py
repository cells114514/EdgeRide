"""Run after building gz_flash and multi_sd. Does not access devices."""
from pathlib import Path
import hashlib
import struct
import zipfile
import zlib

root = Path(__file__).resolve().parents[1]
build = root / "EdgeBoard/.pio/build"
here = root / "MultiCity"
for name in ["partitions.bin", "bootloader.bin"]:
    if (build/"multi_sd"/name).read_bytes() != (build/"gz_flash"/name).read_bytes():
        raise ValueError(f"Layout mismatch: {name}")
firmware = (build/"multi_sd/firmware.bin").read_bytes()
if not firmware.startswith(b'\xe9') or len(firmware) >= 0x600000:
    raise ValueError("Invalid ESP application")
files = {"firmware.bin": firmware, "README.md": (here/"README.md").read_bytes(),
         "maps/cities.csv": (here/"maps/cities.csv").read_bytes()}
for line in files["maps/cities.csv"].decode().splitlines():
    if not line or line.startswith("#"):
        continue
    city = line.split(",")[0]
    name = f"maps/{city}.gzm"
    data = next(path for path in (here/name,root/"Guangzhou"/name) if path.exists()).read_bytes()
    magic, size, checksum = struct.unpack_from("<4sII", data)
    if magic != b"GZM1" or size != len(data)-12 or zlib.crc32(data[12:]) != checksum:
        raise ValueError(name)
    if data[12:] in firmware:
        raise ValueError(f"Unexpected embedded layer: {city}")
    files[name] = data
files["SHA256.txt"] = "".join(f"{hashlib.sha256(v).hexdigest()}  {k}\n" for k,v in files.items()).encode()
output = here/"EdgeRide-MultiCity.zip"
with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as archive:
    for name, content in files.items():
        archive.writestr(name, content)
print(output)
