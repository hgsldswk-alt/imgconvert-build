'''Choose an available iPhone on a matching iOS runtime from simctl JSON.'''
import json
import re
import sys

STORE_PHONES = ('iPhone 16 Plus', 'iPhone 15 Pro Max', 'iPhone 15 Plus', 'iPhone 14 Pro Max',
                'iPhone 14 Plus', 'iPhone 13 Pro Max', 'iPhone 12 Pro Max')


def pick(payload, store_size=False):
    options = []
    for runtime, devices in payload.get('devices', {}).items():
        version = re.search(r'iOS-(\d+)-(\d+)(?:-(\d+))?$', runtime)
        if not version or int(version[1]) < 17:
            continue
        version_key = tuple(int(part or 0) for part in version.groups())
        for device in devices:
            name = device.get('name', '')
            if not device.get('isAvailable') or not name.startswith('iPhone') or not device.get('udid'):
                continue
            if store_size and name not in STORE_PHONES:
                continue
            preference = -STORE_PHONES.index(name) if store_size else int('Pro Max' in name)
            options.append((version_key, preference, device['udid']))
    if not options:
        raise ValueError('No available matching iPhone simulator on iOS 17 or later')
    return max(options)[-1]


if __name__ == '__main__':
    try:
        print(pick(json.load(sys.stdin), store_size='--store-size' in sys.argv))
    except ValueError as exc:
        sys.exit(str(exc))
