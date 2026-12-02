"""Maintain paired progress documents from reviewed stage entries; no commits."""
import argparse,json,re,subprocess
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument("--entry",required=True);a=p.parse_args()
root=Path(__file__).resolve().parents[2];area=root/".build/translation-continuation-2026-12-01"
entry=json.loads(Path(a.entry).read_text());lf=area/"stage-ledger.json"
ledger=json.loads(lf.read_text()) if lf.exists() else {"stages":[]}
assert entry["id"] not in [x["id"] for x in ledger["stages"]]
ledger["stages"].append(entry);ledger["next"]=entry["next"]
order=["E03","E04a","E04b","E05","E06","E07","E08","E09","E10","E11"]
head=subprocess.check_output(["git","rev-parse","--short","HEAD"],cwd=root,text=True).strip()
q=chr(96);start="<!-- translation-continuation-results:start -->";end="<!-- translation-continuation-results:end -->"
for lang,suffix in [("en",""),("ru",".ru")]:
 ru=lang=="ru";nexttext=entry["next"][lang]
 intro="**"+("Следующий шаг: " if ru else "Next step: ")+nexttext+"**"
 lines=[
 "# "+("Контрольная точка исследования перевода" if ru else "Translation research checkpoint"),"",
 "[English](TRANSLATION_CHECKPOINT.md) | **Русский**" if ru else "**English** | [Русский](TRANSLATION_CHECKPOINT.ru.md)","",intro,"",
 ("Полный протокол: [план испытаний](TRANSLATION_TEST_PLAN.ru.md). Задача охватывает все применимые пункты E03–E11; отсутствие условия запуска или блокер не означает успешное измерение." if ru else "Full protocol: [test plan](TRANSLATION_TEST_PLAN.md). The task covers all applicable E03–E11 items; an unmet entry condition or blocker is not a successful measurement."),"",
 "## "+("Принятый контроль" if ru else "Accepted control"),"",
 ("Bn modern Mac — Index 9B, MLX/MLX-metal **0.32.5**, проверенные расширения и **MTP2** (интеграция 3f01fb8). Неизменяемый B0 **0.32.2** сохранён отдельно; compatible использует отдельно закреплённый runtime 0.32.2, а не дерево неизменяемого B0. E00/E01 (759d054), интеграция MLX и E02 (488cf6b) сохраняются; исходная контрольная точка — 7539b10. Повторять их без конкретной причины не нужно." if ru else "Modern Mac Bn is Index 9B, MLX/MLX-metal **0.32.5**, verified extensions and **MTP2** (integration 3f01fb8). Immutable B0 **0.32.2** remains separate; compatibility uses its separately pinned 0.32.2 runtime, not the immutable B0 tree. E00/E01 (759d054), MLX integration and E02 (488cf6b) are retained; the original checkpoint is 7539b10. Do not repeat without a concrete reason."),"",
 "## "+("Маршрут и решения" if ru else "Route and decisions"),"",
 "| "+("Пункт | Состояние / решение | Доказательства" if ru else "Stage | State / decision | Evidence")+" |","|---|---|---|"]
 by={x["id"]:x for x in ledger["stages"]}
 for i in order:
  if i in by:
   x=by[i];ref="../benchmarks/"+x["report"]+"/README"+suffix+".md"
   lines.append("| "+i+" | "+x["decision"][lang]+" | ["+("Отчёт" if ru else "Report")+"]("+ref+") |")
  else:lines.append("| "+i+" | "+("Ожидает своей очереди" if ru else "Pending")+" | — |")
 lines+=["","## "+("Последний завершённый этап" if ru else "Latest completed stage"),"",entry["summary"][lang],"",
 ("Коммит перед записью этапа: "+q+head+q+". Новый локальный коммит указывается в верхнем локальном handoff и истории Git." if ru else "Commit before recording this stage: "+q+head+q+". The resulting local commit is recorded in the top local handoff and Git history."),"",
 "## "+("Следующий запуск" if ru else "Next execution"),"",nexttext,""]
 if entry["next"].get("command"):lines+=[q*3+"sh",entry["next"]["command"],q*3,""]
 lines+=["## "+("Окружение и подготовленные входы" if ru else "Environment and prepared inputs"),"",
 ("Все измерения, загрузки моделей и сборки выполняются на M1 Max 64 GiB. Прямой Commander должен вернуть host_id=m1-max. Тяжёлые задачи выполняются последовательно. Рабочие материалы текущего продолжения: "+q+".build/translation-continuation-2026-12-01/"+q+". Исторические результаты сохраняются." if ru else "All measurements, model downloads and builds run on M1 Max 64 GiB. Direct Commander must return host_id=m1-max. Heavy tasks run sequentially. Current continuation evidence is under "+q+".build/translation-continuation-2026-12-01/"+q+". Historical results remain retained."),"",
 "| "+("Назначение | Путь" if ru else "Purpose | Path")+" |","|---|---|"]
 for label,path in [("Python","Dependencies/build/macos15/StandalonePython/python"),("Bn","Dependencies/build/index-mlx/IndexPython"),("B0",".build/translation-experiments-2026-12-01/baseline/IndexPython"),("Index MLX","model-store/research/index9b-mlx-60fdfb"),("Harness","scripts/research/mac-index-runtime/")]:
  lines.append("| "+label+" | "+q+path+q+" |")
 lines+=["",
 ("Новые модели и генераторы подтверждаются на 100 уникальных RU↔EN примерах (50/50), с 20 заранее отложенными; замороженный корпус — quality-corpus-v1/ в рабочем каталоге продолжения. E09 уже выполнил и разобрал все 100 случаев: прежние heldout20 больше не являются невиденными. Для условного финалиста Hy30 отдельно заморожен e10-hy30-finalist-corpus-v1 с новой отложенной двадцаткой. Повторы не увеличивают число независимых примеров." if ru else "New model/decoder finalists require 100 unique RU↔EN cases (50/50), including 20 preheld cases. The frozen corpus is quality-corpus-v1/ under the continuation work area. E09 has now executed and reviewed all 100: the original heldout20 are no longer unseen. A conditional Hy30 finalist has a separate e10-hy30-finalist-corpus-v1 with 20 newly held cases. Repeats do not increase independent quality sample size."),"",
 "## "+("Приёмка, сохранность и координация" if ru else "Acceptance, preservation and coordination"),"",
 ("iOS исходно остаётся на llama.cpp/Metal/MTP2; Android MTP1 рассматривается отдельно. Simulator и generic arm64 compile не подтверждают физический телефон. Полная голосовая цепочка, фон/возврат, memory pressure, обновление без потери данных и откат получают отдельные фактические статусы в E11." if ru else "The initial iOS path remains llama.cpp/Metal/MTP2; Android MTP1 is a separate profile. Simulator and generic arm64 compilation do not validate a physical phone. Full voice, background/foreground, memory pressure, data-preserving update and rollback receive explicit factual statuses in E11."),"",
 ("Чужие изменения Android, iOS project и двух CSV сохраняются и не включаются в исследовательские коммиты. Настройки, история и пользовательские модели не удаляются. Подпись/экспорт сохранённых архивов выполнены соседней сессией; публикация ею приостановлена по указанию пользователя. Её контрольная точка: .build/signing-readiness-2026-12-01/publication-continuation.json. Это не результат данной исследовательской сессии и не подтверждение новой установки. Здесь не изменяются аккаунты/ключи/профили/настройки подписи, не выполняются Store upload/publication или push." if ru else "Unrelated Android, iOS project and two CSV changes are preserved and excluded from research commits. Settings, history and user models are not removed. The adjacent session reports signing/export of retained archives and publication paused at the user's request; its checkpoint is .build/signing-readiness-2026-12-01/publication-continuation.json. This is separate from research and does not establish a new installation. This session does not change accounts/keys/profiles/signing settings, perform Store upload/publication, or push."),"",
 "## "+("Исторические доказательства" if ru else "Historical evidence"),"",
 "- [E00/E01](../benchmarks/translation-e00-e01-2026-12-01/README.md).",
 "- [MLX](../benchmarks/apple-mlx-integration-2026-12-02/README.md).",
 "- [E02](../benchmarks/translation-e02-hymt3-2026-12-02/README.md).",""]
 (root/("docs/research/TRANSLATION_CHECKPOINT"+suffix+".md")).write_text("\n".join(lines))
 plan=root/("docs/research/TRANSLATION_TEST_PLAN"+suffix+".md");text=plan.read_text()
 text=re.sub(r"\*\*(?:Далее E03:|Next: E03,|Следующий шаг:|Next step:)[^\n]+",intro,text,count=1)
 text=text.replace("[контрольная точка E03]","[актуальная контрольная точка]").replace("[E03 checkpoint]","[current checkpoint]")
 block=start+"\n"+"\n".join("- **"+x["id"]+":** "+x["summary"][lang]+" ["+("Отчёт" if ru else "Report")+"](../benchmarks/"+x["report"]+"/README"+suffix+".md)." for x in reversed(ledger["stages"]))+"\n"+end
 if start in text:text=text[:text.index(start)]+block+text[text.index(end)+len(end):]
 else:
  marker="## Текущее состояние\n\n" if ru else "## Current status\n\n";assert marker in text;text=text.replace(marker,marker+block+"\n\n",1)
 plan.write_text(text)
 state=root/("docs/CURRENT_STATE"+suffix+".md");text=state.read_text()
 block=start+"\n"+"\n\n".join("**"+x["id"]+".** "+x["summary"][lang]+" ["+("Доказательства" if ru else "Evidence")+"](benchmarks/"+x["report"]+"/README"+suffix+".md)." for x in reversed(ledger["stages"]))+"\n"+end
 if start in text:text=text[:text.index(start)]+block+text[text.index(end)+len(end):]
 else:
  split=text.index("\n\n",text.index("\n\n")+2)+2;text=text[:split]+block+"\n\n"+text[split:]
 text=text.replace("Next is E03 Hy‑MT3 7B against accepted Index 9B MLX 0.32.5 + MTP2.","Continuation status is recorded above.")
 state.write_text(text)
lf.write_text(json.dumps(ledger,ensure_ascii=False,indent=2)+"\n")
print(json.dumps({"updated":entry["id"],"stages":len(ledger["stages"]),"next":ledger["next"]},ensure_ascii=False))
