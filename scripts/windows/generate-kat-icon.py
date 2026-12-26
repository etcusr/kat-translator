#!/usr/bin/env python3
"""Format-convert the existing Kat macOS icon to Windows PNG-in-ICO; no new artwork."""
import struct,subprocess,tempfile
from pathlib import Path
root=Path(__file__).resolve().parents[2]
original=root/'apps/macos/KatIcon.icns'
output=root/'apps/windows/Kat.Desktop/Assets/Kat.ico'
with tempfile.TemporaryDirectory() as name:
 d=Path(name);source=d/'original.png'
 subprocess.run(['sips','-s','format','png',str(original),'--out',str(source)],check=True,stdout=subprocess.DEVNULL)
 entries=[]
 for size in (16,24,32,48,64,256):
  p=d/f'{size}.png'
  subprocess.run(['sips','-z',str(size),str(size),str(source),'--out',str(p)],check=True,stdout=subprocess.DEVNULL)
  data=p.read_bytes()
  if data[:8]!=b'\x89PNG\r\n\x1a\n' or struct.unpack('>II',data[16:24])!=(size,size):raise ValueError('bad PNG')
  entries.append((size,data))
 header=struct.pack('<HHH',0,1,len(entries))
 offset=6+16*len(entries)
 for size,data in entries:
  header+=struct.pack('<BBBBHHII',size%256,size%256,0,0,1,32,len(data),offset)
  offset+=len(data)
 output.write_bytes(header+b''.join(data for _,data in entries))
