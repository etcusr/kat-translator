#!/usr/bin/env python3
"""Regenerate Windows Index language and decorative-region data from shared Kat."""
import argparse,json,re
from pathlib import Path
root=Path(__file__).resolve().parents[2]
source=(root/'shared/packages/OfflineCore/Sources/OfflineCore/LanguageSelection.swift').read_text()
rows=re.findall(r'\.init\(id: "([^"]+)", name: "([^"]+)", englishName: "([^"]+)", indexName: "([^"]+)"',source)
assert len(rows)>100 and len(rows)==len({r[0] for r in rows})
flags=(root/'shared/apple/Conversation/LanguageFlag.swift').read_text()
regions={language:region.lower() for region,ids in re.findall(r'"([A-Z]{2})": \[([^]]+)\]',flags) for language in re.findall(r'"([^"]+)"',ids)}
def q(value):return json.dumps(value,ensure_ascii=False)
language='''// Generated from shared OfflineCore/LanguageSelection.swift by scripts/windows/generate-index-languages.py.
using System.Globalization;
namespace Kat.Core;
public static class IndexLanguages
{
    private static readonly (string Code,string English,string Prompt)[] rows={
'''+''.join('        ('+','.join(map(q,(code,en,prompt)))+'),\n' for code,ru,en,prompt in rows)+'''    };
    public static bool Supports(string code)=>rows.Any(x=>x.Code==code);
    public static string PromptName(string code)=>rows.FirstOrDefault(x=>x.Code==code).Prompt??throw new ArgumentException("Unsupported Index language");
    public static IReadOnlyList<Language> All{get;}=rows.Select(x=>{
        string native=x.English;
        try{native=CultureInfo.GetCultureInfo(x.Code).NativeName;}catch(CultureNotFoundException){}
        return new Language(x.Code,x.English,string.IsNullOrWhiteSpace(native)?x.English:native);
    }).OrderBy(x=>x.Name,StringComparer.Ordinal).ToArray();
}
'''
flag='''// Generated from shared macOS LanguageFlag.swift; decorative geographic associations only.
namespace Kat.Desktop;
internal static class LanguageFlagRegions
{
    internal static readonly Dictionary<string,string> Regions=new()
    {
'''+''.join('        ['+q(code)+']='+q(region)+',\n' for code,region in sorted(regions.items()))+'''    };
}
'''
parser=argparse.ArgumentParser();parser.add_argument('--check',action='store_true');args=parser.parse_args()
for name,body in [('apps/windows/Kat.Core/IndexLanguages.cs',language),('apps/windows/Kat.Desktop/LanguageFlagRegions.cs',flag)]:
 path=root/name
 if args.check:assert path.read_text()==body,'Windows language catalog drift: '+name
 else:path.write_text(body)
print(f'Windows: {len(rows)} exact Index catalog rows, {len(regions)} shared decorative flag associations.')
