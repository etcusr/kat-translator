from pathlib import Path
import contextlib
import copy
import hashlib
import io
import json
import math
import tempfile
import time

repo = Path('<REPO>')
analyzer = repo / 'scripts/research/mac-index-runtime/analyze_series.py'
artifact_root = repo / '.build/translation-experiments-2026-12-01'
source = analyzer.read_bytes()
namespace = {'__name__': 'kat_analyzer_synthetic_test', '__file__': str(analyzer)}
exec(compile(source, str(analyzer), 'exec'), namespace)
analyze, main = namespace['analyze'], namespace['main']
digest = lambda data: hashlib.sha256(data).hexdigest()
ids = ['a', 'b', 'mtp-synthetic_long_ru']
checks = []

def require(value, message):
    if not value:
        raise AssertionError(message)

def check(name, action):
    action()
    checks.append({'name': name, 'status': 'PASS'})

def make_rows(identifier, times, changed=False):
    rows = [dict(type='metadata', engine='mlx', repeats=1, corpus_sha256='a'*64,
                 case_ids=ids, measured_orders=[{'seed': 9, 'ids': ids}]),
            dict(type='loaded', seconds=5.0)]
    for i, (case, elapsed, warmup) in enumerate([('warm',9999,True)] + [(case,t,False) for case,t in zip(ids,times)]):
        output = {'a':'текст', 'b':'answer ' if changed else 'answer', ids[2]:'stress'}.get(case,'warm output')
        rows.append(dict(type='result', id=case, pass_number=0 if warmup else 1,
                         warmup=warmup, code=0, output=output, output_sha256=digest(output.encode()),
                         total_seconds=elapsed, count_seconds=0.1, run_seconds=elapsed-0.1,
                         first_useful_seconds=0.2 if case=='a' else None,
                         thermal_valid=True,
                         memory_peak={'footprint':900000 if warmup else 800+i*200,
                                      'resident':1000000 if warmup else 2000+i*200,
                                      'thermal':0, 'metal_allocated':0}))
    rows.extend([dict(type='check', name='pre_cancel', passed=True, code=2), dict(type='completed')])
    return rows

def fixture(root, name):
    folder = root / name
    folder.mkdir()
    runs = []
    records = {}
    for identifier, variant, times, changed in [
        ('a0','base',[1.0,2.0,100.0],False),
        ('b1','candidate',[0.5,1.0,50.0],True),
        ('a-last','base',[1.1,2.2,110.0],False)]:
        runs.append(dict(id=identifier,variant=variant,result=str(folder/(identifier+'.jsonl')),
                         expected_ids=ids,expected_passes=1,time_key='total_seconds'))
        records[identifier] = make_rows(identifier,times,changed)
    return {'folder':folder, 'config':{'runs':runs},'records':records}

def seal(f):
    cfg = f['folder']/'schedule.json'
    statepath = f['folder']/'state.json'
    cfg.write_text(json.dumps(f['config'],ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    receipts=[]
    for run in f['config']['runs']:
        rows=f['records'][run['id']]
        raw=('\n'.join(json.dumps(row,ensure_ascii=False) for row in rows)+'\n').encode()
        Path(run['result']).write_bytes(raw)
        measured=sum(row.get('type')=='result' and row.get('warmup') is False for row in rows)
        skipped=sum(row.get('type')=='skipped' and row.get('warmup') is False for row in rows)
        receipts.append(dict(id=run['id'],variant=run['variant'],result=run['result'],
                             status='completed_with_skips' if skipped else 'completed',exit_code=0,
                             jsonl_sha256=digest(raw), measured_results=measured, skipped_results=skipped))
    state=dict(schema=1,config_sha256=digest(cfg.read_bytes()),
               status='completed_with_skips' if any(r['skipped_results'] for r in receipts) else 'completed',
               runs=receipts)
    statepath.write_text(json.dumps(state,indent=2)+'\n')
    f.update(cfg=cfg,statepath=statepath,state=state)
    return f

def revise_state(f):
    f['statepath'].write_text(json.dumps(f['state'],indent=2)+'\n')

def expect_error(action, fragment):
    try:
        action()
    except (ValueError,FileExistsError) as error:
        require(fragment in str(error), 'unexpected error: '+str(error))
    else:
        raise AssertionError('expected failure: '+fragment)

with tempfile.TemporaryDirectory(prefix='kat-analyze-series-test-') as tmp:
    root=Path(tmp)
    good=seal(fixture(root,'good'))
    before={r['result']:Path(r['result']).read_bytes() for r in good['config']['runs']}
    result=analyze(good['cfg'],good['statepath'],['a0:b1'],'a0:a-last')
    indexed={r['id']:r for r in result['runs']}
    a=indexed['a0']
    check('ordinary_and_stress_separated',lambda:require(a['scopes']['ordinary']['latency']['sum']==3 and a['scopes']['stress']['latency']['sum']==100,'scope sum'))
    check('nearest_rank_even_p50_and_p95',lambda:require(a['scopes']['ordinary']['latency']['p50']==1 and a['scopes']['ordinary']['latency']['p95']==2,'nearest rank'))
    check('warmups_and_checks_excluded',lambda:require(a['measured_count']==3 and a['warmup_count']==1 and a['memory']['process_footprint_sampled_peak_bytes']==1400 and a['codes']['checks']=={'2':1},'warmup/check exclusion'))
    check('component_availability_explicit',lambda:require(a['scopes']['ordinary']['components']['first_useful_seconds']['n']==1 and a['scopes']['ordinary']['components']['first_useful_seconds']['missing']==1,'component missing'))
    basegroup=next(g for g in result['groups'] if g['variant']=='base')
    check('block_mean_and_range_without_ci',lambda:require(math.isclose(basegroup['scope_block_sums']['ordinary']['mean'],3.15) and basegroup['scope_block_sums']['ordinary']['min']==3 and math.isclose(basegroup['scope_block_sums']['ordinary']['max'],3.3),'group blocks'))
    pair=result['pairs'][0]
    check('full_and_exact_output_pair_sums',lambda:require(pair['ordinary_full']['delta_percent']==-50 and pair['ordinary_exact_output_subset']['requests']==1 and pair['ordinary_exact_output_subset']['delta_percent']==-50,'pair sums'))
    check('exact_utf8_trailing_space_difference',lambda:require(pair['outputs']['byte_equal']==2 and pair['outputs']['byte_different']==1 and pair['outputs']['ordinary_byte_equal']==1,'exact output difference'))
    check('drift_same_variant_and_order',lambda:require(math.isclose(result['drift']['ordinary_full']['delta_percent'],10),'drift'))
    check('raw_outputs_preserved',lambda:require(all(Path(p).read_bytes()==raw for p,raw in before.items()),'raw changed'))
    check('no_output_text_in_summary',lambda:require('текст' not in json.dumps(result,ensure_ascii=False) and 'answer ' not in json.dumps(result),'summary leaked raw text'))
    output=good['folder']/'summary.json'
    with contextlib.redirect_stdout(io.StringIO()):
        main(['--config',str(good['cfg']),'--receipts',str(good['statepath']),'--output',str(output),'--pair','a0:b1','--drift','a0:a-last'])
    saved=output.read_bytes()
    check('exclusive_output_and_utf8_hash',lambda:expect_error(lambda:main(['--config',str(good['cfg']),'--receipts',str(good['statepath']),'--output',str(output)]),'File exists'))
    require(output.read_bytes()==saved,'output overwritten')
    check('duplicate_pair_rejected',lambda:expect_error(lambda:analyze(good['cfg'],good['statepath'],['a0:b1','a0:b1']),'Duplicate pair'))

    def invalid(name, mutate, fragment, pair_args=(), after_seal=None):
        f=fixture(root,name)
        mutate(f)
        seal(f)
        if after_seal:
            after_seal(f)
        check(name,lambda:expect_error(lambda:analyze(f['cfg'],f['statepath'],pair_args),fragment))

    invalid('jsonl_checksum_rejected',lambda f:None,'SHA-256 mismatch',
            after_seal=lambda f:Path(f['config']['runs'][0]['result']).write_bytes(Path(f['config']['runs'][0]['result']).read_bytes()+b'\n'))
    invalid('running_state_rejected',lambda f:None,'not final/completed',
            after_seal=lambda f:(f['state'].update(status='running'),revise_state(f)))
    invalid('failed_receipt_rejected',lambda f:None,'not successfully completed',
            after_seal=lambda f:(f['state']['runs'][0].update(status='failed',exit_code=1),revise_state(f)))
    invalid('bool_exit_code_rejected',lambda f:None,'not successfully completed',
            after_seal=lambda f:(f['state']['runs'][0].update(exit_code=False),revise_state(f)))
    invalid('missing_case_rejected',lambda f:f['records']['a0'].pop(3),'missing, duplicate or unexpected')
    invalid('duplicate_case_rejected',lambda f:f['records']['a0'].insert(4,copy.deepcopy(f['records']['a0'][3])),'missing, duplicate or unexpected')
    invalid('failed_jsonl_rejected',lambda f:f['records']['a0'].insert(-1,{'type':'failed'}),'invalid completion')
    invalid('failed_functional_check_rejected',lambda f:f['records']['a0'][-2].update(passed=False),'functional validation')
    invalid('thermal_rejected',lambda f:f['records']['a0'][3]['memory_peak'].update(thermal=2),'missing/unsafe thermal')
    invalid('nonfinite_latency_rejected',lambda f:f['records']['a0'][3].update(total_seconds=float('nan')),'Nonfinite JSON')
    invalid('recorded_output_hash_rejected',lambda f:f['records']['a0'][3].update(output_sha256='0'*64),'recorded output SHA-256')
    invalid('different_seed_pair_rejected',lambda f:f['records']['b1'][0]['measured_orders'][0].update(seed=10),'different order seed',['a0:b1'])
    invalid('different_corpus_pair_rejected',lambda f:f['records']['b1'][0].update(corpus_sha256='b'*64),'different corpus hash',['a0:b1'])
    def change_order(f):
        rows=f['records']['b1']
        rows[3],rows[4]=rows[4],rows[3]
        rows[0]['measured_orders'][0]['ids']=['b','a',ids[2]]
    invalid('different_actual_order_pair_rejected',change_order,'actual case orders differ',['a0:b1'])

    opus=fixture(root,'opus_skip')
    opus['config']['runs']=opus['config']['runs'][:1]
    run=opus['config']['runs'][0]
    run['time_key']='request_seconds'
    run['allowed_skips']={ids[2]:{'reason':'input_limit','min_prompt_tokens':481}}
    rows=opus['records']['a0']
    rows[0]={'type':'metadata','engine':'cpu','repeats':1,'order_seed':0,'artifacts':{'corpus':{'sha256':'a'*64}}}
    for row in rows:
        if row.get('type')=='result':
            row['request_seconds']=row.pop('total_seconds')
    rows[5]={'type':'skipped','id':ids[2],'pass_number':1,'warmup':False,'code':1,
             'reason':'input_limit','prompt_tokens':499,'thermal_valid':True,
             'memory_peak':{'footprint':1400,'thermal':0}}
    seal(opus)
    skipresult=analyze(opus['cfg'],opus['statepath'])
    check('allowed_input_limit_skip_accounted',lambda:require(skipresult['runs'][0]['skipped_count']==1 and skipresult['runs'][0]['scopes']['ordinary']['complete'] and skipresult['runs'][0]['scopes']['ordinary']['latency']['sum']==3 and not skipresult['runs'][0]['scopes']['all']['complete'],'allowed skip'))
    check('incomplete_blocks_not_averaged',lambda:require(skipresult['groups'][0]['scope_block_sums']['all']['n']==0 and skipresult['groups'][0]['scope_block_sums']['ordinary']['mean']==3,'incomplete block averages'))
    run.pop('allowed_skips')
    seal(opus)
    check('unauthorized_skip_rejected',lambda:expect_error(lambda:analyze(opus['cfg'],opus['statepath']),'unexpected/unproven skipped'))
    failedoutput=opus['folder']/'must_not_exist.json'
    check('failure_leaves_no_summary',lambda:expect_error(lambda:main(['--config',str(opus['cfg']),'--receipts',str(opus['statepath']),'--output',str(failedoutput)]),'unexpected/unproven skipped'))
    require(not failedoutput.exists(),'failed analysis wrote output')

audit={'schema_version':1,'kind':'synthetic_stdlib_analyzer_checks','status':'PASS','generated_unix':time.time(),
       'analyzer':str(analyzer),'analyzer_sha256':digest(source),'checks':checks,
       'fixture_scope':'Synthetic fixtures only in auto-cleaned temporary directory; no real benchmark results, model imports, inference or GPU.',
       'preserved_artifacts':'This audit is retained; synthetic translations are not real benchmark outputs.'}
target=artifact_root/'analyzer-synthetic-checks.json'
with target.open('x',encoding='utf-8') as stream:
    stream.write(json.dumps(audit,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({'status':'PASS','checks':len(checks),'audit':str(target),'analyzer_sha256':digest(source),'audit_sha256':digest(target.read_bytes())}))
