using System.Globalization;
using System.Text;

namespace Kat.Desktop;

/// Only the preview is shortened. Copy, share, save and search always use
/// the exact stored original and translation.
internal static class HistoryPreview
{
    internal const int Limit=240;
    internal static bool IsLong(string value)
    {
        int breaks=0,characters=0;
        var rest=value.AsSpan();
        while(!rest.IsEmpty){
            if(++characters>Limit)return true;
            if(rest[0] is '\r' or '\n' or '\u0085' or '\u2028' or '\u2029')
                if(++breaks>2)return true;
            // A CR/LF pair, combining marks and joined emoji are single
            // text elements. No offset array for the rest of the document.
            rest=rest[StringInfo.GetNextTextElementLength(rest)..];
        }
        return false;
    }

    internal static string Text(string value)
    {
        if(!IsLong(value))return value;
        var result=new StringBuilder(Limit+1);
        var rest=value.AsSpan();
        bool space=false;
        int count=0;
        while(!rest.IsEmpty){
            int length=StringInfo.GetNextTextElementLength(rest);
            var element=rest[..length];
            rest=rest[length..];
            if(char.IsWhiteSpace(element[0])){space=result.Length!=0;continue;}
            if(space){
                if(count++==Limit)return result.Append('…').ToString();
                result.Append(' ');space=false;
            }
            if(count++==Limit)return result.Append('…').ToString();
            result.Append(element);
        }
        return result.ToString();
    }
}
