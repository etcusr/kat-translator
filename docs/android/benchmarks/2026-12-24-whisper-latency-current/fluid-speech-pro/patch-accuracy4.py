"""Research only: add explicit activation precision to exact publisher graph, no weight changes."""
import pathlib,sys,hashlib
def vi(b,i):
 n=0;s=0
 while True:
  c=b[i];i+=1;n|=(c&127)<<s
  if c<128:return n,i
  s+=7
def v(n):
 out=bytearray()
 while n>127:out.append((n&127)|128);n>>=7
 out.append(n);return bytes(out)
def field(n,b):return v((n<<3)|2)+v(len(b))+b
def fs(b):
 i=0
 while i<len(b):
  a=i;k,i=vi(b,i);w=k&7;n=k>>3
  if w==0:t,i=vi(b,i)
  elif w==2:l,i=vi(b,i);t=b[i:i+l];i+=l
  elif w==5:t=b[i:i+4];i+=4
  elif w==1:t=b[i:i+8];i+=8
  else:raise ValueError(w)
  yield n,t,b[a:i]
def one(b,k):return next((v for n,v,_ in fs(b) if n==k),None)
def patch(b):
 result=[];count=0
 for n,g,raw in fs(b):
  if n!=7:result.append(raw);continue
  out=[]
  for k,node,old in fs(g):
   if k==1 and one(node,4)==b'MatMulNBits':
    attrs={one(a,1):one(a,3) for m,a,_ in fs(node) if m==5}
    assert attrs[b'bits']==8 and attrs[b'block_size']==128 and b'accuracy_level' not in attrs
    a=field(1,b'accuracy_level')+v((3<<3)|0)+v(4)+v((20<<3)|0)+v(2)
    out.append(field(1,node+field(5,a)));count+=1
   else:out.append(old)
  result.append(field(7,b''.join(out)))
 return b''.join(result),count
p=pathlib.Path(sys.argv[1])
for name in ['encoder-model','decoder','joiner']:
 f=p/(name+'.int8.onnx');out,n=patch(f.read_bytes());target=p/(name+'.accuracy4.int8.onnx')
 target.write_bytes(out);print(name,n,hashlib.sha256(out).hexdigest())
