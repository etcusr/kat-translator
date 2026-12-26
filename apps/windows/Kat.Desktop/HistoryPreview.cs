using System.Globalization;

namespace Kat.Desktop;

/// Mac desktop history presentation only. Exact stored strings and all
/// explicit copy/save/share actions always use the complete original.
internal static class HistoryPreview
{
    internal const int Limit=240;
    internal static bool IsLong(string value){
        int breaks=0;
        for(int i=0;i<value.Length;i++){
            if(value[i]=='\r'){if(i+1<value.Length&&value[i+1]=='\n')i++;breaks++;}
            else if(value[i] is '\n' or '\u0085' or '\u2028' or '\u2029')breaks++;
            if(breaks>2)return true;
        }
        return value.Length>Limit&&StringInfo.ParseCombiningCharacters(value).Length>Limit;
    }
    internal static string Text(string value){
        if(!IsLong(value))return value;
        string single=string.Join(" ",value.Split((char[]?)null,StringSplitOptions.RemoveEmptyEntries));
        int[] positions=StringInfo.ParseCombiningCharacters(single);
        return positions.Length>Limit?single[..positions[Limit]]+"…":single;
    }
}
