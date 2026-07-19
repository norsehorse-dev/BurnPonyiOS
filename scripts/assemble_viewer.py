#!/usr/bin/env python3
# Assembles server/public/viewer.html from its three auditable parts:
# web/viewer.template.html, web/burnpony_strings.js, and
# shared/burnpony_crypto.js. Run with --verify to confirm the shipped
# viewer.html is byte-identical to what these parts produce.

import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
template = (root / "web" / "viewer.template.html").read_text()
strings = (root / "web" / "burnpony_strings.js").read_text()
core = (root / "shared" / "burnpony_crypto.js").read_text()

out = template.replace("/*__CRYPTO_CORE__*/", core).replace("/*__STRINGS__*/", strings)
target = root / "server" / "public" / "viewer.html"

if "--verify" in sys.argv:
    if target.read_text() == out:
        print("OK: viewer.html matches its parts byte for byte")
        sys.exit(0)
    print("MISMATCH: viewer.html differs from what the parts produce")
    sys.exit(1)

target.write_text(out)
print(f"wrote {target} ({len(out.splitlines())} lines)")
