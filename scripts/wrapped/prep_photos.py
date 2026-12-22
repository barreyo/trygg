#!/usr/bin/env python3
"""Crops/rotates the source photos in config.json into 900x1200 (3:4) JPEGs.

    python3 -I prep_photos.py <config.json> <assets_dir>

Each entry of photos.sources is {"src": path, "rotate": "cw|ccw|180", "crop": "w:h:x:y"}.
Rotation happens first, then the crop (in the rotated image's pixels). Anything not
3:4 after that is center-cropped to 3:4. Tight crops are how photos with other people
in them are kept to Astrid only.
"""
import json
import os
import subprocess
import sys

ROTATE = {'cw': 'transpose=1', 'ccw': 'transpose=2', '180': 'transpose=1,transpose=1'}


def main():
    cfg = json.load(open(sys.argv[1]))
    out_dir = sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)
    for name, s in cfg.get('photos', {}).get('sources', {}).items():
        src = os.path.expanduser(s['src'])
        if not os.path.exists(src):
            sys.exit(f"photo '{name}': {src} not found")
        filters = []
        if s.get('rotate'):
            filters.append(ROTATE[s['rotate']])
        if s.get('crop'):
            filters.append('crop=' + s['crop'])
        filters.append('scale=900:1200:force_original_aspect_ratio=increase:flags=lanczos,crop=900:1200')
        subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-i', src, '-vf', ','.join(filters), '-q:v', '3',
                        os.path.join(out_dir, name + '.jpg')], check=True)
        print('photo', name)


if __name__ == '__main__':
    main()
