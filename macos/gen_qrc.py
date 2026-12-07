#!/usr/bin/env python3
"""Embed the shared faceplate with only STRUM's macOS visual replacement."""
from pathlib import Path
import xml.etree.ElementTree as ET

mac = Path(__file__).resolve().parent
linux = mac.parent / 'linux'
out = mac / 'build'
out.mkdir(exist_ok=True)
tree = ET.parse(linux / 'qml.qrc')
for resource in tree.getroot():
    for entry in resource:
        source = linux / entry.text
        if resource.attrib['prefix'] == '/ui' and entry.attrib['alias'] == 'StrumStrip.qml':
            source = mac / 'ui/StrumStrip.qml'
        entry.text = str(source)
    if resource.attrib['prefix'] == '/ui':
        ET.SubElement(resource, 'file', alias='StrumOpticalCells.qml').text = str(mac / 'ui/StrumOpticalCells.qml')
        for asset in sorted((mac / 'ui/optics').glob('*.svg')):
            ET.SubElement(resource, 'file', alias='optics/' + asset.name).text = str(asset)
ET.indent(tree, space='  ')
tree.write(out / 'mac-qml.qrc', encoding='unicode')
