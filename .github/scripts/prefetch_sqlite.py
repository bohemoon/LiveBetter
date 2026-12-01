"""Warm sqlite3's verified hook cache, avoiding stale GitHub asset redirects.

The cache layout is the one used by the pinned Flutter 3.50.1 toolchain.
The library version and expected SHA256 come from the resolved sqlite3 package.
"""
import hashlib
import json
from pathlib import Path
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request


app = Path(__file__).resolve().parents[2] / 'app'
config_path = app / '.dart_tool/package_config.json'
config = json.loads(config_path.read_text(encoding='utf-8'))
package = next(p for p in config['packages'] if p['name'] == 'sqlite3')
package_uri = urllib.parse.urljoin(config_path.as_uri(), package['rootUri'])
package_dir = Path(urllib.request.url2pathname(urllib.parse.urlparse(package_uri).path))
metadata = (package_dir / 'lib/src/hook/asset_hashes.dart').read_text(encoding='utf-8')
tag = re.search(r"releaseTag\s*=\s*'([^']+)'", metadata).group(1)
hashes = dict(re.findall(r"'([^']+)':\s*'([0-9a-f]{64})'", metadata))
filename = sys.argv[1]
if filename not in {'libsqlite3.x64.linux.so', 'libsqlite3.arm64.android.so'}:
    raise SystemExit('Unsupported SQLite CI target')
expected = hashes[filename]
cache = app / '.dart_tool/hooks_runner/shared/sqlite3/build' / ('download-' + expected[:8])
target = cache / 'libsqlite3.so'
if target.exists() and hashlib.sha256(target.read_bytes()).hexdigest() == expected:
    print('SQLite cache verified:', filename)
    raise SystemExit(0)

url = 'https://github.com/simolus3/sqlite3.dart/releases/download/' + tag + '/' + filename
for attempt in range(3):
    # A fresh query avoids reusing a cached redirect with an expired asset JWT.
    request = urllib.request.Request(url + '?ci=' + str(time.time_ns()),
                                     headers={'User-Agent': 'LiveBetter-CI', 'Cache-Control': 'no-cache'})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            content = response.read()
        if hashlib.sha256(content).hexdigest() != expected:
            raise SystemExit('SQLite dependency checksum mismatch')
        cache.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
        print('Downloaded and verified SQLite:', filename, expected)
        break
    except (urllib.error.URLError, TimeoutError):
        if attempt == 2:
            raise SystemExit('SQLite download failed after three attempts') from None
        time.sleep(2)
