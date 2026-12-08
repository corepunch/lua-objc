"""Simulator Security reads entitlements from Mach-O sections, not the host signature."""
import argparse
from pathlib import Path
import plistlib


def entitlements(identifier, requested=None):
    app_id = 'SIMULATOR.' + identifier
    return {**(requested or {}), 'application-identifier': app_id, 'keychain-access-groups': [app_id]}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--identifier', required=True)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--entitlements', type=Path)
    args = parser.parse_args()
    requested = plistlib.loads(args.entitlements.read_bytes()) if args.entitlements else None
    args.out.write_bytes(plistlib.dumps(entitlements(args.identifier, requested)))
