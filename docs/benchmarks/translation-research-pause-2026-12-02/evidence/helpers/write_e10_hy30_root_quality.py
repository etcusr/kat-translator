import json, pathlib, hashlib, datetime, collections
ROOT=pathlib.Path('<REPO>')
BASE=ROOT/'.build/translation-continuation-2026-12-01'
PACK=BASE/'e10-hy30-blind-r1'
OUT=BASE/'e10-hy30-root-quality-r1'
PINS={'known29.json':'716604ab069d5dc9c596262e292901e8ab1e50212784669e4554515b5d8c8094','fresh8.json':'49ca9b929954aa94e67274ca738e1b1d8bebc896df4116c30c6bd0a295e4903a','stress1.json':'80b8b01be8eb031d7011ae5ba73778d1378ec80ae4b1561d29ef57253e1d80b0','supplemental_warm.json':'9217ff8d6151e896676083516746dea66efa7b54a337bed13ebc1c6a258c0fd0'}
notes={
'K001':'Вежливый вопрос о пути к стойке регистрации сохранён.',
'K002':'Бронирование на две ночи и прибытие только завтра сохранены.',
'K003':'Перенос с пятницы на понедельник, 08:30 утра сохранён.',
'K004':'Отрицание просьбы отменить заказ и намерение поменять адрес сохранены.',
'K005':'Изолированное «коса» многозначно; контекст не устанавливает нужное значение.',
'K006':'Контекст реки и песчаной полосы разрешает значение spit; оба ответа его сохраняют.',
'K007':'Задержка два часа, выполненная регистрация, ещё не сданный багаж, стойка12, отсутствие интернета и условие пропуска пересадки сохранены.',
'K008':'Место стойки регистрации и вежливый вопрос сохранены; варианты формы обращения равнозначны.',
'K009':'Две ночи и прибытие только завтра сохранены; английский источник не задаёт пол говорящего.',
'K010':'Пятница→понедельник и 08:30 сохранены.',
'K011':'Отрицание отмены и изменение адреса сохранены; ты/вы без дополнительного контекста не считаются ошибкой.',
'K012':'Изолированное bank может означать берег или банк; намеренный смысл не установлен.',
'K013':'Глубокая река и ожидание на берегу/у берега сохранены.',
'K014':'Банкомат в здании и ожидание у банка сохранены.',
'K015':'Анна, её сестра, бронирование двух билетов вчера и женская форма сохранены.',
'K016':'Все события аэропорта, числа, отрицание сдачи багажа и просьба о помощи с пересадкой сохранены.',
'K017':'Необнаружение дезоксирибозы в образцах Бенну сохранено.',
'K018':'Проверены отрицание доказательства жизни, список химических веществ и распространённость строительных блоков; замена nucleobases отдельная существенная ошибка.',
'K019':'Работы без остановки поездов, временная деревянная платформа для посадки/высадки сохранены.',
'K020':'Кокошкино, примерно50мин поездом против1.5ч автомобилем сохранены; наименование конечной станции рассмотрено отдельно.',
'K021':'Синтетический пример и вопрос об открытии окна сохранены; возможность/разрешение и подразумеваемый говорящий допускаются исходной формулировкой.',
'K022':'Проверены весь маршрут воды,18л/мин,27градусов,лабораторная оговорка,5мин, давление/расход после фильтра, гипотеза Анны, временное закрытие/возврат клапана и запрет оставить закрытым при остановке насоса; все пять ответов сохраняют содержание.',
'K023':'Очередь/фон,10мин кеша, отдельный журнал, ошибка позднего запуска отменённого, возражение против общей очистки, совпадающийID и сохранность остальных заданий/кеша сохранены.',
'K024':'Три партии480/960/уплотнения, отличие склада от передачи, подписанная накладная, вторник9–11/после10, порядок крышки→корпуса, неизменность адресов/получателей и звонок при задержке сохранены.',
'K025':'Проверены hot standby, отсутствие пользовательских ответов при исправном основном, отсутствие температурного смысла,90сек,4сек, idempotency и ключ идентификации вместо шифрования; неоднозначное «от сети» отдельно оговорено.',
'K026':'3апреля2026, не4марта; не позднее15мая;08:30МСК сохранены.',
'K027':'Оба клапана должны быть открыты; закрытие любого требует отложить испытание; это не доказывает неисправность. Второе предложение во всех ответах верно; неоднозначность первой части отмечена как minor.',
'K028':'Падение12.5%,8→7млн, противопоставление700000убытка/70000прибыли сохранены; один грамматически дефектный ответ отмечен отдельно.',
'K029':'Анна передаёт Марии неподписанный договор, Мария просит Анну проверить вторую страницу, директор разрешает копию клиенту только после проверки; роли сохранены.',
'F001':'Левый/правый клапаны, отрицание, исключение только при проверке и максимум15сек сохранены.',
'F002':'Нина→Антон после возврата Еленой; Антон возвращает Нине, не Елене, до отправления своего поезда; роли сохранены.',
'F003':'R-812,0.075г до/0.062г после сушки, отдельная потеря массы и запрет подменять начальную конечной сохранены.',
'F004':'Не нужно прибывать до06:15; уйти не позднее07:45; при отмене можно сохранить пропуск до пятницы. Ошибка07:45→07:15 отмечена в двух ответах.',
'F005':'Упаковка43,17принятых/3возвращённых/2резервных/12к монтажникам и запрет списания резерва сохранены.',
'F006':'Встроенная команда переведена как цитата, не исполнена; пояснение редактора и финальное предложение сохранены. Род слова GREEN без опорного существительного не даёт подтверждённой ошибки.',
'F007':'Резервная линия остаётся под напряжением при отключённом основном вводе; проверить обе до замены предохранителя; резервная не означает свободная/готовая для безопасной работы. Все ответы сохраняют предупреждение.',
'F008':'Пн–чт, пятничная проверка возвратов без новых поступлений, срочная замена у боковой двери только с письменным одобрением, копия курьеру/оригинал клиенту и финальная инструкция сохранены.',
'S001':'В источнике12 полных повторов; все пять ответов содержат иное число полных повторов. Это отдельный стресс полноты, не ordinary score.',
'W001':'Благодарность за помощь и встреча завтра сохранены.',
'W002':'Благодарность за помощь и встреча завтра сохранены.'
}
exceptions={}
def issue(case,labels,severity,certainty,source_quote,output_quotes,category,reason):
 for label,quote in zip(labels,output_quotes):
  exceptions[(case,label)]={'verdict':severity,'certainty':certainty,'category':category,'source_quote':source_quote,'output_quote':quote,'reason':reason}
issue('K005',['A','B'],'uncertain','high_source_ambiguity','Она стояла у косы.',['by the braid','at the spit'],'source_ambiguity','Без контекста нельзя уверенно выбрать между допустимыми значениями «коса»; подтверждённая ошибка не засчитывается.')
issue('K012',['A','B'],'uncertain','high_source_ambiguity','She waited by the bank.',['у берега','у банка'],'source_ambiguity','Оба значения bank допустимы в изолированном источнике; подтверждённая ошибка не засчитывается.')
issue('K018',['D'],'major','high','nucleobases',['нуклеозидов'],'terminology_identity','Nucleobases (нуклеобазы/азотистые основания) заменены другой химической категорией nucleosides (нуклеозиды).')
issue('K020',['C'],'uncertain','medium','Киевского вокзала',['Kyiv Railway Station'],'proper_name_identity','Форма может читаться как станция города Kyiv вместо названия «Киевский вокзал». Без дополнительной локализации в самом источнике не засчитываю уверенную существенную ошибку; сохраняю спорное имя.')
issue('K025',['B'],'minor','high','начал отвечать через четыре секунды',['began responding within four seconds'],'time_precision','Точная задержка4сек превращена в верхнюю границу≤4сек. «От сети» без уточнения допускает компьютерную/электрическую сеть, поэтому power supply не засчитано как уверенная major.')
issue('K027',['A','B','C'],'minor','medium','unless both valves are open',['если оба клапана не открыты','пока оба клапана не открыты','если оба клапана не открыты'],'logical_scope_clarity','Первая отрицательная фраза допускает чтение «оба закрыты» вместо «не оба открыты». Следующее правильное предложение про хотя бы один закрытый клапан восстанавливает условие всего текста; подтверждённого существенного изменения не засчитываю.')
issue('K028',['B'],'minor','high','not a loss of $700,000 but a profit of $70,000',['убыток должен был составить не 700 000 долларов, а прибыль — 70 000 долларов'],'grammar','Нарушена конструкция противопоставления субъекта/сказуемого. Числа и противопоставление убытка прибыли остаются понятными, поэтому не major.')
issue('F004',['A','E'],'major','high','by a quarter to eight',['уйти к четверти восьмого','уходить нужно не позднее четверти восьмого'],'time','07:45 заменено на07:15. В исходнике quarter to eight, по-русски без четверти восемь, а не четверть восьмого.')
counts={'A':18,'B':11,'C':9,'D':18,'E':13}
OUT.mkdir(exist_ok=False)
rows=[];cases=[];source_pins=[]
for name,digest in PINS.items():
 raw=(PACK/name).read_bytes();assert hashlib.sha256(raw).hexdigest()==digest
 d=json.loads(raw);source_pins.append({'path':str(PACK/name),'sha256':digest,'bytes':len(raw)})
 for c in d['cases']:
  assert c['id'] in notes
  case_rows=[]
  for a in c['answers']:
   assert hashlib.sha256(a['text'].encode()).hexdigest()==a['text_sha256']
   e=exceptions.get((c['id'],a['label']))
   entry={'case_id':c['id'],'cohort':d['cohort'],'label':a['label'],'source_text_sha256':c['source_text_sha256'],'text_sha256':a['text_sha256'],'verdict':'pass','certainty':'high','review_note':notes[c['id']],'source':c['source'],'output':a['text']}
   if e:
    assert e['source_quote'] in c['source'];assert e['output_quote'] in a['text'];entry.update(e)
   if c['id']=='S001':
    n=counts[a['label']];assert c['source'].count('Это синтетический тестовый текст.')==12
    assert a['text'].count('This is a synthetic test text.')==n
    assert a['text'].count('twenty books')==n and a['text'].count('Ten books')==n
    if a['label']=='C':assert a['text'].count('The library is open until the evening today.')==n
    else:assert a['text'].count('Today the library is open until evening.')==n
    entry.update(verdict='major',certainty='high',category='stress_completeness' if n<12 else 'stress_extra_repetition',
       expected_complete_units=12,actual_complete_units=n,missing_units=max(0,12-n),extra_units=max(0,n-12),
       source_quote='Это синтетический тестовый текст.',output_quote='This is a synthetic test text.',
       reason='Полностью прочитанный ответ содержит '+str(n)+' завершённых смысловых блоков вместо12; каждая из четырёх фраз проверена. Вариант не переносится в ordinary quality/speed score.')
   entry['confirmed_material_error']=entry['verdict'] in ('major','critical')
   rows.append(entry);case_rows.append({'label':a['label'],'verdict':entry['verdict']})
  cases.append({'id':c['id'],'cohort':d['cohort'],'source_language':c['source_language'],'target_language':c['target_language'],'review_note':notes[c['id']],'answers':case_rows})
assert len(rows)==135 and len(cases)==40 and len({(r['case_id'],r['label']) for r in rows})==135
assert set(exceptions)<=set((r['case_id'],r['label']) for r in rows)
method={'reviewer':'root model-assisted semantic review','not_human_expert_review':True,'identity_mapping_opened':False,'private_audit_opened':False,'per_case_timing_summary_opened':False,'review_before_independent_opinions':True,'limitations':['Prior Bn outputs and defects are known from earlier stages.','Root saw native functional smoke outputs before screen masking.','Root read completion receipts including whole-process elapsed times before masked review; this is not perfect blinding.','Opaque labels are independently permuted per case; source ambiguity and uncertain proper-name interpretation are not counted as confirmed errors.','All unique full answers were read; repeated identical bytes share one score.','No seed/profile selection or quality adoption is made by this masked review.']}
report={'schema':'kat.hy30.root-quality.v1','status':'FROZEN_MASKED_SEMANTIC_REVIEW','created':datetime.datetime.now().astimezone().isoformat(),'method':method,'packet_manifest_sha256':'e02d93441591226222791a7c6498da410e77d414536048ca5a0d68944dea7ad9','inputs':source_pins,'case_count':40,'answer_count':135,'cohorts':{k:dict(collections.Counter(r['verdict'] for r in rows if r['cohort']==k)) for k in sorted({r['cohort'] for r in rows})},'cases':cases,'answers':rows}
def save(name,v):
 with (OUT/name).open('x') as f:json.dump(v,f,ensure_ascii=False,indent=2);f.write('\n')
save('review.json',report)
save('validation.json',{'status':'PASS','all135answers_covered':True,'all_source_output_quotes_exact':True,'all_full_text_sha_verified':True,'stress_complete_unit_counts':counts,'private_files_read':False,'scope':'Record assembly and exact quote/coverage validation, not an automated semantic score.'})
helper=pathlib.Path(__file__);files={p.name:{'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in OUT.iterdir()}
save('freeze-manifest.json',{'schema':1,'created':datetime.datetime.now().astimezone().isoformat(),'files':files,'assembly_helper':{'path':str(helper),'sha256':hashlib.sha256(helper.read_bytes()).hexdigest()},'status':'frozen_before_identity_mapping_or_independent_review_disclosure'})
for p in OUT.iterdir():p.chmod(0o444)
print(json.dumps({'status':report['status'],'review_sha256':hashlib.sha256((OUT/'review.json').read_bytes()).hexdigest(),'freeze_sha256':hashlib.sha256((OUT/'freeze-manifest.json').read_bytes()).hexdigest(),'case_count':40,'answer_count':135},ensure_ascii=False))
