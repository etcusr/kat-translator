#!/usr/bin/env python3
"""Own EN/ZH fixture texts; explicit file synthesis with already installed system voices."""
import argparse, array, hashlib, json, pathlib, platform, subprocess, wave
CASES=[
('omni-fresh-en-01','en','The train leaves at nine. Please wait at the north entrance.',['nine','north entrance']),
('omni-fresh-en-02','en','Do not restart the pump. The backup valve is still open.',['do not restart','backup valve','still open']),
('omni-fresh-en-03','en','My reservation is for two nights, not three. Breakfast is included.',['two, not three nights','breakfast included']),
('omni-fresh-en-04','en','Change the order from fifteen to fifty units, and keep the original price.',['15 to 50','unchanged price']),
('omni-fresh-zh-01','zh','火车九点出发。请在北门等我。',['nine','north entrance']),
('omni-fresh-zh-02','zh','不要重启水泵。备用阀门还开着。',['do not restart pump','backup valve still open']),
('omni-fresh-zh-03','zh','我预订了两个晚上，不是三个。房费包含早餐。',['two, not three nights','breakfast included']),
('omni-fresh-zh-04','zh','请把订单从十五件改成五十件，价格保持不变。',['15 to 50','unchanged price'])]
def sha(p):return hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest()
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--out',type=pathlib.Path,required=True)
    p.add_argument('--en-voice',default='Samantha (English (US))');p.add_argument('--zh-voice',default='Tingting')
    p.add_argument('--synthesize',action='store_true',help='Generate files only, no microphone or speaker')
    a=p.parse_args();out=a.out.resolve();repo=pathlib.Path(__file__).resolve().parents[3]
    if not out.is_relative_to(repo/'.build') or out.exists():raise SystemExit('Choose a fresh research directory under .build')
    out.mkdir(parents=True)
    rows=[]
    for ident,source,text,checks in CASES:
        txt=out/(ident+'.txt');txt.write_text(text+'\n')
        rows.append({'id':ident,'source':source,'target':'zh' if source=='en' else 'en','transcript':text,
            'text_file':txt.name,'text_sha256':sha(txt),'semantic_checks':checks,
            'origin':'synthetic-local-system-voice','voice':a.en_voice if source=='en' else a.zh_voice,'words_per_minute':170,
            'wav':ident+'.wav','wav_sha256':None,'duration_seconds':None})
    manifest={'schema':'kat.omni.audio-fixtures.v1','corpus':'fresh E10 own texts; not prior E00/E03 or public benchmark',
        'live_microphone':False,'speaker_playback':False,'synthesized':False,
        'usage':'Local research; system-voice synthesized audio is not licensed here for redistribution',
        'cases':rows}
    (out/'prepared-corpus.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    if not a.synthesize:print('Prepared texts/recipe only: '+str(out/'prepared-corpus.json'));return
    if platform.system()!='Darwin' or platform.machine()!='arm64':raise SystemExit('M1 Mac only')
    inventory=subprocess.check_output(['/usr/bin/say','-v','?'],text=True)
    (out/'installed-voices.txt').write_text(inventory)
    for voice,lang in [(a.en_voice,'en_US'),(a.zh_voice,'zh_CN')]:
        if not any(line.startswith(voice+' ') and lang in line for line in inventory.splitlines()):
            raise SystemExit('Selected voice not in installed inventory; do not download one implicitly: '+voice)
    for r in rows:
        aiff=out/(r['id']+'.aiff');wav=out/r['wav']
        argv=['/usr/bin/say','-v',r['voice'],'-r','170','-f',str(out/r['text_file']),'-o',str(aiff)]
        subprocess.run(argv,check=True)
        convert=['/usr/bin/afconvert',str(aiff),str(wav),'-f','WAVE','-d','LEI16@16000','-c','1']
        subprocess.run(convert,check=True)
        with wave.open(str(wav),'rb') as f:
            if (f.getnchannels(),f.getsampwidth(),f.getframerate())!=(1,2,16000):raise RuntimeError('Unexpected PCM format')
            duration=f.getnframes()/f.getframerate();samples=array.array('h',f.readframes(f.getnframes()))
        r.update(wav_sha256=sha(wav),duration_seconds=duration,aiff_sha256=sha(aiff),synthesis_argv=argv,
            conversion_argv=convert,absolute_peak=max(abs(x) for x in samples)/32768,window_class='short<=8s' if duration<=8 else 'long>8s')
    manifest['synthesized']=True;manifest['installed_voices_sha256']=sha(out/'installed-voices.txt')
    (out/'fixtures.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    print(str(out/'fixtures.json'))
if __name__=='__main__':main()
