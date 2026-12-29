using Kat.Core;

namespace Kat.Smoke;

internal static class BoundaryAcceptance
{
    internal static void Overlap()
    {
        (string before,string after,string expected)[] cases=[
            ("Цена 1.2","12 рублей","12 рублей"),
            ("Температура −5","5 градусов","5 градусов"),
            ("amount .5","5 dollars","5 dollars"),
            ("Порог -3","3 процента","3 процента"),
            ("в 12:30","1230 единиц","1230 единиц"),
            ("Скидка 20%","20 билетов","20 билетов"),
            ("meet at A-12","A12 today","A12 today"),
            ("I can't","cant see","cant see"),
            ("Use C++","C next","C next"),
            ("make a résumé","résumé now","now"),
            ("один ДВА.","два, потом три","потом три"),
            ("до конца","до конца",""),
            ("one two","two   three\n  four","three\n  four"),
            ("..." ,"... ещё","... ещё"),
            ("слово","   ",""),
        ];
        int failed=0;
        foreach(var (before,after,expected) in cases){
            if(NemoRecognizer.NewWords(before,after,true)!=expected){
                Console.WriteLine($"OVERLAP_MISMATCH {before} / {after}");failed++;
            }
            if(NemoRecognizer.NewWords(before,after,false)!=after.Trim())throw new Exception("Pause removed a repeated word.");
        }
        if(failed!=0)throw new Exception($"Changed {failed} of {cases.Length} overlap cases.");
        Console.WriteLine($"OVERLAP_PASS {cases.Length} boundaries, with and without forced overlap.");
    }
}
