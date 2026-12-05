import pathlib, struct, sys
src, out=map(pathlib.Path,sys.argv[1:])
entries = {
  'icp4':'icon_16x16.png', 'icp5':'icon_32x32.png', 'ic11':'icon_16x16@2x.png',
  'ic12':'icon_32x32@2x.png', 'ic07':'icon_128x128.png', 'ic13':'icon_128x128@2x.png',
  'ic08':'icon_256x256.png', 'ic14':'icon_256x256@2x.png', 'ic09':'icon_512x512.png',
  'ic10':'icon_512x512@2x.png'
}
parts=[]
for tag,name in entries.items():
    data=(src/name).read_bytes()
    assert data.startswith(b'\x89PNG\r\n\x1a\n')
    parts.append(tag.encode()+struct.pack('>I',len(data)+8)+data)
payload=b''.join(parts)
out.write_bytes(b'icns'+struct.pack('>I',len(payload)+8)+payload)
