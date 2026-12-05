"""Craft Anything entrypoint. The product itself is native SwiftUI/C++, not Python UI."""
from pathlib import Path
import os
import subprocess
import sys
root = Path(__file__).resolve().parent
bundle = Path.home() / 'Library/Developer/Projects/Still/Build/Products/Release/Still.app'
binary = bundle / 'Contents/MacOS/Still'
sources = list((root/'Sources').rglob('*')) + [root/'Package.swift',root/'build.sh',root/'Still.entitlements',root/'macOS-Info.plist',root/'Tests/check_spatial_signing.py']
# Explicit signing inputs are revalidated by build.sh, even when source mtimes match.
rebuild = bool(os.environ.get('STILL_SIGNING_IDENTITY') or os.environ.get('STILL_PROVISIONING_PROFILE'))
rebuild = rebuild or not binary.exists() or any(p.is_file() and p.stat().st_mtime > binary.stat().st_mtime for p in sources)
if not rebuild:
    check = subprocess.run([sys.executable, str(root/'Tests/check_spatial_signing.py'), str(bundle), '--basic'], capture_output=True)
    rebuild = check.returncode != 0
if rebuild:
    subprocess.run(['bash',str(root/'build.sh')],cwd=root,check=True)
if '--screenshot' in sys.argv:
    idx = sys.argv.index('--screenshot')+1
    if idx >= len(sys.argv) or not sys.argv[idx] or sys.argv[idx].startswith('--'):
        sys.exit('Usage: main.py --screenshot <file.png>')
    sys.argv[idx] = str(Path(sys.argv[idx]).resolve())
    result = subprocess.run([str(binary),*sys.argv[1:]],cwd=root,capture_output=True,text=True)
    (bundle.parent/'launch.log').write_text(repr(sys.argv)+'\n'+str(Path.cwd())+'\n'+result.stdout+result.stderr+'\nexit='+str(result.returncode))
    print(result.stdout,end='')
    print(result.stderr,end='',file=sys.stderr)
    sys.exit(result.returncode)
os.execv(str(binary),[str(binary),*sys.argv[1:]])
