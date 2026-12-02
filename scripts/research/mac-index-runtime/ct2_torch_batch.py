#!/usr/bin/env python3
"""Research-only batched adapter around the unchanged production PyTorch MPS Engine.
Both language models remain resident, as in production. No CPU fallback.
"""
from opus_bench import Mps

class TorchBatch(Mps):
    def __init__(self,model):
        super().__init__(model)
        self.actual_loads=0
        original_load=self.engine.load
        def counted_load(direction):
            model=original_load(direction)
            self.actual_loads+=1
            return model
        self.engine.load=counted_load
    def info(self):
        return dict(device="mps",effective_compute_type="float16",load_count=self.actual_loads,
            loaded=bool(self.engine.models),loaded_directions=sorted(self.engine.models),
            implementation="unchanged production Engine plus this batch adapter")
    def prepare(self,item):
        before=self.info()
        direction,_=self.request_input(item["source"],item["target"],item["text"])
        if self.engine.stopped():
            return dict(code=2,direction=direction,actual_loads=0,model_loaded=False,cache_hit=False,
                runtime_before=before,runtime_after=self.info())
        self.engine.model_for(direction);self.engine.torch.mps.synchronize()
        after=self.info();loads=after["load_count"]-before["load_count"]
        return dict(code=0,direction=direction,actual_loads=loads,model_loaded=bool(loads),cache_hit=not loads,
            runtime_before=before,runtime_after=after)
    def batch(self,items,beam,token_budget,capacity=65536):
        engine=self.engine;torch=engine.torch
        routes=[self.request_input(x["source"],x["target"],x["text"]) for x in items]
        if len({x[0] for x in routes})!=1:raise ValueError("Batch direction mismatch")
        direction=routes[0][0];tokenizer=engine.tokenizers[direction]
        lengths=[len(tokenizer(x[1],truncation=False).input_ids) for x in routes]
        if max(lengths)>480 or sum(lengths)>token_budget:
            return dict(code=1,outputs=[dict(id=x["id"],code=1,output="") for x in items])
        if engine.stopped():return dict(code=2,outputs=[dict(id=x["id"],code=2,output="") for x in items])
        inputs=tokenizer([x[1] for x in routes],return_tensors="pt",padding=True,truncation=False)
        model=engine.model_for(direction)
        if not all(p.device.type=="mps" and p.dtype==torch.float16 for p in model.parameters()):
            raise RuntimeError("Unexpected actual PyTorch backend/precision")
        with torch.inference_mode():
            result=model.generate(**inputs.to("mps"),num_beams=beam,max_new_tokens=512,
                                  do_sample=False,stopping_criteria=engine.stopping)
        torch.mps.synchronize();sequences=result.tolist()
        if engine.stopped():return dict(code=2,outputs=[dict(id=x["id"],code=2,output="") for x in items])
        if len(sequences)!=len(items):raise RuntimeError("Incomplete PyTorch batch")
        outputs=[]
        for item,ids in zip(items,sequences):
            # Batch pads already-finished sequences. Trim only after their first generated EOS.
            eos=model.config.eos_token_id
            end=next((i for i in range(1,len(ids)) if ids[i]==eos),None)
            complete=end is not None and end+1<513
            ids=ids[:end+1] if end is not None else ids
            output=tokenizer.decode(ids,skip_special_tokens=True).strip() if complete else ""
            code=0 if complete and output and len(output.encode())+1<=capacity else 1
            outputs.append(dict(id=item["id"],code=code,output=output if code==0 else "",
                                generated_token_ids=ids,eos_observed=complete))
        return dict(code=0,outputs=outputs)
    def unload(self):
        self.engine.models.clear();self.engine.torch.mps.synchronize();self.engine.torch.mps.empty_cache()
    def close(self):self.unload()

class TorchPool:
    def __init__(self,args,direction_map):
        if direction_map is not None or args.residency!=2 or args.device!="mps" or args.compute!="float16" or args.expected_compute!="float16":
            raise ValueError("Existing PyTorch product requires legacy directions, residency2 and explicit MPS float16")
        self.adapter=TorchBatch(args.model);self.created=False
    def get(self,item):
        created=not self.created;self.created=True
        return self.adapter,created
    def info(self):
        info=self.adapter.info()
        return dict(created_contexts=1,evicted_contexts=0,live_contexts=1,runtimes={"pytorch":info},
                    total_actual_loads=info["load_count"])
    def unload(self):self.adapter.unload()
    def close(self):self.adapter.close()
