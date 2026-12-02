"""Runtime processor API repair only. Raw bound manifests remain unchanged.
AutoProcessor5.6 multimodal scanning requires content to be a list of blocks.
"""
import copy, hashlib, json

def canonical_sha(value):
    return hashlib.sha256(json.dumps(value,ensure_ascii=False,separators=(',',':')).encode('utf-8')).hexdigest()

def semantic_view(messages):
    result=[]
    for message in messages:
        content=message['content']
        parts=[{'type':'text','text':content}]if isinstance(content,str)else content
        assert isinstance(parts,list)
        represented=[]
        for index,part in enumerate(parts):
            assert isinstance(part,dict)
            if part['type']in('text','input_text'):
                represented.append({'index':index,'kind':'text','utf8_sha256':hashlib.sha256(part['text'].encode('utf-8')).hexdigest()})
            elif part['type']=='image':
                represented.append({'index':index,'kind':'image','reference':part['image']})
            else:raise AssertionError('Unsupported existing prompt block type')
        result.append({'role':message['role'],'parts':represented})
    return result

def adapt_prompt_messages(raw_messages):
    original=copy.deepcopy(raw_messages);formatted=copy.deepcopy(raw_messages);wrapped=[]
    for index,message in enumerate(formatted):
        content=message['content']
        if isinstance(content,str):
            message['content']=[{'type':'text','text':content}];wrapped.append(index)
        else:assert isinstance(content,list)
    assert original==raw_messages,'Adapter must never mutate raw prompt or manifest row'
    assert len(original)==len(formatted)
    for old,new in zip(original,formatted):
        assert {k:v for k,v in old.items()if k!='content'}=={k:v for k,v in new.items()if k!='content'}
        if isinstance(old['content'],str):assert new['content']==[{'type':'text','text':old['content']}]
        else:assert old['content']==new['content']
    before=semantic_view(original);after=semantic_view(formatted);assert before==after
    proof={'raw_prompt_sha256':canonical_sha(original),'processor_prompt_sha256':canonical_sha(formatted),
        'raw_semantic_text_role_image_sha256':canonical_sha(before),
        'processor_semantic_text_role_image_sha256':canonical_sha(after),
        'role_order_UTF8_text_and_image_slots_identical':True,
        'wrapped_string_content_message_indices':wrapped,'raw_prompt_mutated':False}
    return formatted,proof
