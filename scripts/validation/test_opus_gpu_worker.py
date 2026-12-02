import importlib.util,sys,unittest
from pathlib import Path
P=Path(__file__).resolve().parents[2]/'shared/native/OpusGPU/opus_gpu.py'
spec=importlib.util.spec_from_file_location('opus_gpu',P);mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
class Contracts(unittest.TestCase):
 def test_all_six_directions_and_literal_text(self):
  for language,tag in [('ru','rus'),('uk','ukr'),('be','bel')]:
   self.assertEqual(mod.request_input('en',language,'Hello\nworld'),('en-zle','>>'+tag+'<< Hello\nworld'))
   self.assertEqual(mod.request_input(language,'en','Text'),('zle-en','Text'))
 def test_unsupported_pair_is_not_silent_pivot(self):
  for pair in [('ru','uk'),('en','de'),('auto','en'),('ru','ru')]:
   with self.assertRaises(ValueError):mod.request_input(*pair,'text')
 def test_complete_output_requires_eos_below_limit(self):
  self.assertTrue(mod.complete([99,4,0],0))
  self.assertFalse(mod.complete([99,4],0))
  self.assertFalse(mod.complete([99]*512+[0],0))
class Worker(unittest.TestCase):
 # Audit 22.10 (B25): both direction models stay loaded; a dialogue RU<->EN reloaded a 480 MB model every turn.
 def test_direction_models_stay_loaded(self):
  engine=object.__new__(mod.Engine);engine.models={};loads=[]
  engine.load=lambda direction:loads.append(direction) or direction
  for direction in ('en-zle','zle-en','en-zle','zle-en'):self.assertEqual(engine.model_for(direction),direction)
  self.assertEqual(loads,['en-zle','zle-en'])
 # Audit 22.10 (B25): a cancel line stops the running request by id; the worker keeps serving.
 def test_cancel_stops_running_request_and_worker_continues(self):
  import io,json,os,threading,time
  class Fake:
   stopped=staticmethod(lambda:False)
   def count(self,request):return {'code':0,'count':1}
   def run(self,request):
    end=time.monotonic()+10
    while request['text']=='slow' and not self.stopped() and time.monotonic()<end:time.sleep(0.005)
    return {'code':2} if self.stopped() else {'code':0,'text':'ok'}
  read,write=os.pipe();stdin=os.fdopen(read,'rb');requests=os.fdopen(write,'wb',buffering=0)
  lines=[];out=type('Out',(),{'write':lambda self,text:lines.append(text),'flush':lambda self:None})()
  threading.Thread(target=mod.serve,args=(Fake(),stdin,out),daemon=True).start()
  send=lambda **request:requests.write((json.dumps(request)+'\n').encode())
  def reply(count):
   end=time.monotonic()+5
   while sum(text.count('\n') for text in lines)<count and time.monotonic()<end:time.sleep(0.005)
   return [json.loads(line) for line in ''.join(lines).splitlines()][count-1]
  self.assertTrue(reply(1)['ready'])
  send(command='run',id=1,text='slow',source='en',target='ru');time.sleep(0.1);start=time.monotonic()
  send(command='cancel',id=1);self.assertEqual(reply(2),{'code':2,'id':1});self.assertLess(time.monotonic()-start,1)
  send(command='run',id=2,text='fast',source='en',target='ru');self.assertEqual(reply(3),{'code':0,'text':'ok','id':2})
  send(command='cancel',id=3);send(command='run',id=3,text='slow',source='en',target='ru');self.assertEqual(reply(4),{'code':2,'id':3})
  send(command='cancel',id=1);send(command='count',id=4,text='x',source='en',target='ru');self.assertEqual(reply(5),{'code':0,'count':1,'id':4})
  send(command='nope',id=5);self.assertEqual(reply(6),{'code':-1,'id':5})
  requests.close()

class BatchContracts(unittest.TestCase):
 def engine(self, *, lengths=None, sequences=None):
  from contextlib import nullcontext
  from types import SimpleNamespace
  engine=object.__new__(mod.Engine)
  engine.cancelled=False;engine.stopped=lambda:engine.cancelled
  engine.loads=[];engine.generated=[];engine.decoded=[];engine.syncs=[]
  class Inputs(dict):
   def to(self,device):
    if device!='mps':raise AssertionError(device)
    return self
  class Tokenizer:
   def __call__(self,text,**kwargs):
    if isinstance(text,list):return Inputs(input_ids=text)
    return SimpleNamespace(input_ids=[1]*(lengths or {}).get(text,4))
   def decode(self,ids,**kwargs):
    engine.decoded.append(ids)
    if getattr(engine,'cancel_during_decode',False):engine.cancelled=True
    return '' if ids[1]==0 else 'translation-'+str(ids[1])
  class Model:
   config=SimpleNamespace(eos_token_id=0)
   def generate(self,**kwargs):
    engine.generated.append(kwargs)
    if getattr(engine,'cancel_during_generate',False):engine.cancelled=True
    rows=sequences if sequences is not None else [[99,11+i,0,99] for i in range(len(kwargs['input_ids']))]
    return SimpleNamespace(tolist=lambda:rows)
  engine.tokenizers={'en-zle':Tokenizer(),'zle-en':Tokenizer()}
  engine.models={};engine.load=lambda direction:engine.loads.append(direction) or Model()
  engine.torch=SimpleNamespace(inference_mode=nullcontext,mps=SimpleNamespace(synchronize=lambda:engine.syncs.append(True)))
  engine.stopping=object()
  return engine
 def request(self,texts,**extra):return dict(source='ru',target='en',texts=texts,**extra)
 def test_padding_and_decoder_start_eos_do_not_fake_completion(self):
  self.assertEqual(mod.batch_complete_ids([0,8,0,99,99],0),[0,8,0])
  self.assertIsNone(mod.batch_complete_ids([0,8,9],0))
  self.assertIsNone(mod.batch_complete_ids([99]*512+[0],0))
  self.assertEqual(len(mod.batch_complete_ids([99]*511+[0,99],0)),512)
 def test_group_validation_precedes_model_load(self):
  for texts in ([],['x']*9,'x',[1],['']):
   with self.subTest(texts=texts):
    engine=self.engine()
    with self.assertRaises(ValueError):engine.run_batch(self.request(texts))
    self.assertEqual(engine.loads,[]);self.assertEqual(engine.generated,[])
  for extra in ({'beam':1},{'source':'ru','target':'de'}):
   engine=self.engine();request=self.request(['x']);request.update(extra)
   with self.assertRaises(ValueError):engine.run_batch(request)
   self.assertEqual(engine.loads,[])
 def test_total_budget_and_eight_item_boundary(self):
  engine=self.engine(lengths={'x':120})
  reply=engine.run_batch(self.request(['x']*8))
  self.assertEqual(len(reply['items']),8);self.assertTrue(all(x['code']==0 for x in reply['items']))
  engine=self.engine(lengths={'x':481,'y':480})
  with self.assertRaises(ValueError):engine.run_batch(self.request(['x','y']))
  self.assertEqual(engine.loads,[])
 def test_input_limit_retries_only_the_oversized_item(self):
  engine=self.engine(lengths={'too-long':481,'ok':4})
  reply=engine.run_batch(self.request(['too-long','ok']))
  self.assertEqual(reply,{'code':0,'items':[{'code':1},{'code':0,'text':'translation-11'}]})
  self.assertEqual(engine.generated[0]['input_ids'],['ok'])
 def test_output_limits_and_padding_are_individual(self):
  engine=self.engine(sequences=[[99,11,0,99],[99,12,13,99],[99]*512+[0],[99,0,99]])
  self.assertEqual(engine.run_batch(self.request(['a','b','c','d'])),
   {'code':0,'items':[{'code':0,'text':'translation-11'},{'code':1},{'code':1},{'code':1}]})
  self.assertEqual(engine.decoded,[[99,11,0],[99,0]])
 def test_fixed_profile_and_original_order(self):
  engine=self.engine();reply=engine.run_batch(self.request(['first','second']))
  call=engine.generated[0]
  self.assertEqual(call['input_ids'],['first','second']);self.assertEqual(call['num_beams'],5)
  self.assertEqual(call['max_new_tokens'],512);self.assertIs(call['do_sample'],False)
  self.assertIs(call['stopping_criteria'],engine.stopping)
  self.assertEqual([x['text'] for x in reply['items']],['translation-11','translation-12'])
 def test_cancel_before_load_during_generate_and_postprocess_discards_every_item(self):
  for phase in ('before','generate','decode'):
   with self.subTest(phase=phase):
    engine=self.engine()
    if phase=='before':engine.cancelled=True
    else:setattr(engine,'cancel_during_'+phase,True)
    self.assertEqual(engine.run_batch(self.request(['a','b'])),{'code':2})
    if phase=='before':self.assertEqual(engine.loads,[])
    engine.cancelled=False;engine.cancel_during_generate=False;engine.cancel_during_decode=False
    self.assertEqual(engine.run_batch(self.request(['a','b']))['code'],0)
    self.assertEqual(engine.loads,['zle-en'])
 def test_all_oversized_items_do_not_load_model(self):
  engine=self.engine(lengths={'x':481})
  self.assertEqual(engine.run_batch(self.request(['x'])),{'code':0,'items':[{'code':1}]})
  self.assertEqual(engine.loads,[])
 def test_incomplete_batch_is_error_not_truncated_success(self):
  engine=self.engine(sequences=[[99,11,0]])
  with self.assertRaises(RuntimeError):engine.run_batch(self.request(['a','b']))

class BatchWire(unittest.TestCase):
 def test_batch_cancellation_watermark_and_reuse(self):
  import io,json,os,threading,time
  started=threading.Event()
  class Fake:
   stopped=staticmethod(lambda:False)
   def run_batch(self,request):
    if request['texts']==['slow']:
     started.set();end=time.monotonic()+3
     while not self.stopped() and time.monotonic()<end:time.sleep(.001)
    # Deliberately return content even after cancellation: serve must discard it.
    return {'code':0,'items':[{'code':0,'text':'ok'}]}
  read,write=os.pipe();stdin=os.fdopen(read,'rb');writer=os.fdopen(write,'wb',buffering=0)
  lines=[];out=type('Out',(),{'write':lambda self,text:lines.append(text),'flush':lambda self:None})()
  thread=threading.Thread(target=mod.serve,args=(Fake(),stdin,out),daemon=True);thread.start()
  def send(**request):writer.write((json.dumps(request)+'\n').encode())
  def reply(number):
   end=time.monotonic()+4
   while sum(text.count('\n') for text in lines)<number and time.monotonic()<end:time.sleep(.001)
   return [json.loads(line) for line in ''.join(lines).splitlines()][number-1]
  try:
   self.assertTrue(reply(1)['ready'])
   send(command='run_batch',id=1,source='ru',target='en',texts=['slow']);self.assertTrue(started.wait(2))
   send(command='cancel',id=1);self.assertEqual(reply(2),{'code':2,'id':1})
   send(command='run_batch',id=2,source='ru',target='en',texts=['fast'])
   self.assertEqual(reply(3),{'code':0,'items':[{'code':0,'text':'ok'}],'id':2})
   send(command='cancel',id=1)
   send(command='run_batch',id=3,source='ru',target='en',texts=['fast']);self.assertEqual(reply(4)['code'],0)
   send(command='cancel',id=4)
   send(command='run_batch',id=4,source='ru',target='en',texts=['fast'])
   self.assertEqual(reply(5),{'code':2,'id':4})
  finally:
   writer.close();thread.join(2);stdin.close()

if __name__=='__main__':unittest.main()
