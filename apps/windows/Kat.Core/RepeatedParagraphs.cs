using System.Text;

namespace Kat.Core;

// Each engine translates complete paragraphs independently. Reuse only
// successful results within this single request (one model and direction).
// Whitespace between paragraphs stays in the original sequence.
internal sealed class RepeatedParagraphs
{
    private readonly Dictionary<string,string?> results=new(StringComparer.Ordinal);
    private int remaining=65536;
    internal static RepeatedParagraphs? Plan(string[] pieces)
    {
        if(pieces.Length<3)return null;
        RepeatedParagraphs? repeated=null;
        var seen=new HashSet<string>(StringComparer.Ordinal);
        foreach(string piece in pieces){
            if(piece.Length is 0 or >4096||char.IsWhiteSpace(piece[0]))continue;
            if(seen.Count>=256&&!seen.Contains(piece))continue;
            if(!seen.Add(piece))(repeated??=new()).results.TryAdd(piece,null);
        }
        return repeated;
    }

    internal bool Append(string source,StringBuilder output)
    {
        if(!results.TryGetValue(source,out var text)||text==null)return false;
        output.Append(text);
        return true;
    }

    internal void Remember(string source,StringBuilder output,int start)
    {
        int count=output.Length-start;
        if(count<=0||count>remaining||!results.ContainsKey(source))return;
        results[source]=output.ToString(start,count);
        remaining-=count;
    }
}
