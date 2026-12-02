"""Three original source input rows for audio only; one frozen shared LLM graph.
Hook reaches initial prompt and subsequent cached decode embedding lookups.
"""
import contextlib,contextvars,hashlib
class AudioInputRows:
 def __init__(self,embedding,rows,token_ids,expected_sha):
  import torch
  assert rows.dtype==torch.bfloat16 and list(rows.shape)==[3,4096]
  assert list(token_ids)==[248070,248071,248076]
  self.embedding=embedding;self.token_ids=list(token_ids);self.rows=rows.to(embedding.weight.device);self.expected_sha=dict(expected_sha)
  for i,tid in enumerate(self.token_ids):assert hashlib.sha256(rows[i].contiguous().view(torch.uint8).cpu().numpy().tobytes()).hexdigest()==expected_sha[str(tid)]
  assert self.rows.data_ptr()!=embedding.weight.data_ptr()
  self.buffer_before={'data_ptr':self.rows.data_ptr(),'version':self.rows._version}
  self.active=contextvars.ContextVar('audio_source_input_rows',default=False);self.lookup_calls=0;self.overridden_tokens=0
  self.parameter_before={'object_id':id(embedding.weight),'data_ptr':embedding.weight.data_ptr(),'version':embedding.weight._version}
  def hook(module,args,kwargs,value):
   if not self.active.get():return value
   ids=args[0]if args else kwargs.get('input')
   assert ids is not None and value.shape[:-1]==ids.shape
   self.lookup_calls+=1;out=None
   for i,tid in enumerate(self.token_ids):
    mask=ids==tid;n=int(mask.sum())
    if n:
     if out is None:out=value.clone()
     out[mask]=self.rows[i].to(value.device,value.dtype);self.overridden_tokens+=n
   return value if out is None else out
  self.handle=embedding.register_forward_hook(hook,with_kwargs=True)
 @contextlib.contextmanager
 def audio_context(self):
  assert not self.active.get();token=self.active.set(True)
  try:yield
  finally:self.active.reset(token);self.assert_frozen()
 def assert_frozen(self):
  assert self.buffer_before=={'data_ptr':self.rows.data_ptr(),'version':self.rows._version}
  import torch
  for i,tid in enumerate(self.token_ids):assert hashlib.sha256(self.rows[i].contiguous().view(torch.uint8).cpu().numpy().tobytes()).hexdigest()==self.expected_sha[str(tid)]
  e=self.embedding.weight;assert self.parameter_before=={'object_id':id(e),'data_ptr':e.data_ptr(),'version':e._version};assert not e.requires_grad and e.grad is None
 def audit(self):
  self.assert_frozen();return {'scope':'Audioinputlookupcontextonly, initialpromptandgeneratedtokenlookups','source_ids':self.token_ids,'source_row_sha256':self.expected_sha,'lookup_calls':self.lookup_calls,'overridden_tokens':self.overridden_tokens,'audio_context_active':self.active.get(),'embedding_parameter_unchanged':True,'shared_LLM_copies_added':0,'buffer_bytes':3*4096*2}
