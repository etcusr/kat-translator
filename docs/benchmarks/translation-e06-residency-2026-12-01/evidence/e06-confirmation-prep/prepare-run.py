from pathlib import Path
import subprocess,os,json,plistlib,time
root=Path('<REPO>');b=root/'.build/translation-continuation-2026-12-01';prep=b/'e06-confirmation-prep'
host=Path('<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e06-20261201-r1')
state=json.loads((b/'e06-app-build-r1/state.json').read_text());assert state['status']=='completed' and state['exit_code']==0 and all(state['settings_preserved'].values())
r=json.loads((host/'preparation.json').read_text());env=dict(os.environ,**r['command_environment'])
def run(name,args):
 p=subprocess.run(args,cwd=root,env=env,capture_output=True,text=True)
 (prep/(name+'.log')).write_text(p.stdout+p.stderr)
 assert p.returncode==0,(name,p.stderr[-2000:])
 return p.stdout
run('fixtures',['/usr/bin/python3','-B','scripts/research/mac-index-runtime/e06_app_confirmation.py','fixtures','--host-root',str(host)])
app=host/'DerivedData/Build/Products/Release/Kat translator.app'
ent=run('signed-entitlements',['/usr/bin/codesign','-d','--entitlements',':-',str(app)]);plistlib.loads(ent.encode());ep=prep/'signed-entitlements.plist';ep.write_text(ent)
original=host/'DerivedData/Build/Products/KatTranslatorMac_macosx27.2-arm64.xctestrun'
seal=host/'e05-e06-run-r1'
run('seal',['/usr/bin/python3','-B','scripts/research/mac-index-runtime/e05_prepare_app_host.py','seal','--prepared',str(host/'preparation.json'),'--app',str(app),'--xctestrun',str(original),'--signed-entitlements',str(ep),'--opus-path',str(host.parent/'e05-20261201-r1/public-fixtures/opus-big'),'--directions-path',str(host/'public-fixtures/TranslationPackages'),'--output',str(seal),'--result-name','E06UnusedSeal.xcresult'])
series=host/'e05-e06-series-r1'
run('schedule',['/usr/bin/python3','-B','scripts/research/mac-index-runtime/e06_app_confirmation.py','schedule','--sealed-launch',str(seal/'launch.json'),'--fixtures-manifest',str(host/'public-fixtures/manifest.json'),'--output',str(series)])
print(json.dumps({'status':'prepared_not_run','schedule':str(series/'schedule.json'),'fixture':str(host/'public-fixtures/manifest.json'),'resources':str(seal/'e05-resources.json')}),flush=True)
