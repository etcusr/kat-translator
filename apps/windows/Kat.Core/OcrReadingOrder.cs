using System.Text;

namespace Kat.Core;

public enum OcrReadingOrder { Standard, Table, Columns }

/// Conservative geometric permutation matching the shared Apple still-image
/// layout policy. Never guess a structure: preserve the entire ordinary
/// document on ambiguous geometry, overlapping regions or unsupported script.
public static class OcrReadingLayout
{
    private sealed record Box(OcrLine Line,double X,double Y,double Right,double Bottom)
    {internal double W=>Right-X;internal double H=>Bottom-Y;internal double Center=>Y+H/2;}
    private static double Median(IEnumerable<double> values){
        var v=values.Order().ToArray();return v.Length%2==0?(v[v.Length/2-1]+v[v.Length/2])/2:v[v.Length/2];
    }
    private static IOrderedEnumerable<Box> ByX(IEnumerable<Box> v)=>v.OrderBy(b=>b.X).ThenBy(b=>b.Y).ThenBy(b=>b.W).ThenBy(b=>b.H).ThenBy(b=>b.Line.Text,StringComparer.Ordinal);
    private static IOrderedEnumerable<Box> ByY(IEnumerable<Box> v)=>v.OrderBy(b=>b.Center).ThenBy(b=>b.X).ThenBy(b=>b.Y).ThenBy(b=>b.W).ThenBy(b=>b.H).ThenBy(b=>b.Line.Text,StringComparer.Ordinal);
    private static bool Unsupported(Rune scalar)=>scalar.Value is >=0x0590 and <=0x08ff or >=0xfb1d and <=0xfdff or >=0xfe70 and <=0xfeff or >=0x10800 and <=0x10fff or >=0x1e800 and <=0x1eeff or >=0x200e and <=0x200f or >=0x202a and <=0x202e or >=0x2066 and <=0x2069;
    public static (OcrDocument Document,OcrReadingOrder Applied) Apply(OcrDocument document,int width,int height,OcrReadingOrder order){
        var input=document.Lines;if(order==OcrReadingOrder.Standard||width<=0||height<=0||input.Count is <6 or >256)return(document,OcrReadingOrder.Standard);
        if(input.Any(b=>b.Left<0||b.Top<0||b.Right>width||b.Bottom>height||b.Right<=b.Left||b.Bottom<=b.Top||string.IsNullOrWhiteSpace(b.Text)||b.Text.EnumerateRunes().Any(Unsupported)))return(document,OcrReadingOrder.Standard);
        // Normalize absolute edges directly. Adding normalized offsets can
        // make two touching rows appear to overlap by one rounding unit.
        var boxes=input.Select(b=>new Box(b,b.Left/(double)width,b.Top/(double)height,b.Right/(double)width,b.Bottom/(double)height)).ToArray();
        Box[]? structured=order switch{OcrReadingOrder.Table=>ShortGridRows(boxes)??Table(boxes),OcrReadingOrder.Columns=>Columns(boxes),_=>null};
        if(structured==null||structured.Length!=boxes.Length||structured.Distinct().Count()!=boxes.Length||!boxes.ToHashSet().SetEquals(structured))return(document,OcrReadingOrder.Standard);
        return (new OcrDocument(structured.Select(b=>b.Line).ToArray()),order);
    }
    private static Box[]? ShortGridRows(Box[] input){
        if(input.Length%2!=0||input.Any(b=>b.Line.Text.Length>32||b.Line.Text.Any(char.IsWhiteSpace)))return null;
        bool hasLetter=false;
        foreach(var b in input)foreach(var rune in b.Line.Text.EnumerateRunes())if(Rune.IsLetter(rune)){
            if(rune.Value is not (>=0x0041 and <=0x024f or >=0x0370 and <=0x052f or >=0x1e00 and <=0x1fff or >=0xa640 and <=0xa69f))return null;
            hasLetter=true;
        }
        if(!hasLetter)return null;
        var sorted=input.OrderBy(b=>b.Y).ThenBy(b=>b.X).ToArray();var left=new List<Box>();var right=new List<Box>();double previousBottom=0;
        for(int i=0;i<sorted.Length;i+=2){
            var a=sorted[i];var b=sorted[i+1];double top=Math.Min(a.Y,b.Y),bottom=Math.Max(a.Bottom,b.Bottom),overlap=Math.Min(a.Bottom,b.Bottom)-Math.Max(a.Y,b.Y);
            if(top<previousBottom||overlap<Math.Max(a.H,b.H)*.5)return null;
            previousBottom=bottom;if(a.X<b.X){left.Add(a);right.Add(b);}else{left.Add(b);right.Add(a);}
        }
        static bool Aligned(IEnumerable<Box> v)=>Math.Min(v.Max(b=>b.X)-v.Min(b=>b.X),v.Max(b=>b.Right)-v.Min(b=>b.Right))<.025;
        if(left.Max(b=>b.Right)>=right.Min(b=>b.X)||!Aligned(left)||!Aligned(right))return null;
        return left.Zip(right,(a,b)=>new[]{a,b}).SelectMany(pair=>pair).ToArray();
    }
    private static Box[]? Table(Box[] input){
        var rows=new List<List<Box>>();
        foreach(var b in ByY(input)){
            if(rows.LastOrDefault() is {} row&&Math.Abs(b.Center-Median(row.Select(x=>x.Center)))<=.45*Math.Min(b.H,Median(row.Select(x=>x.H))))row.Add(b);
            else rows.Add([b]);
        }
        rows=rows.Select(row=>ByX(row).ToList()).ToList();
        var multi=Enumerable.Range(0,rows.Count).Where(i=>rows[i].Count>1).ToArray();
        if(multi.Length<3)return null;int first=multi[0],last=multi[^1];
        if(multi.Length!=last-first+1||rows[first].Count is <3 or >8||first>1||rows.Count-last-1>1)return null;
        var anchors=rows[first].Select(b=>b.X).ToArray();
        if(anchors.Zip(anchors.Skip(1),(a,b)=>b-a).Any(gap=>gap<.08))return null;
        foreach(var row in rows.Skip(first).Take(last-first+1)){
            if(row.Count!=anchors.Length||row.Zip(anchors,(b,x)=>Math.Abs(b.X-x)).Any(d=>d>.035)||row.Zip(row.Skip(1),(a,b)=>a.Right>b.X).Any(overlap=>overlap))return null;
        }
        if(rows.Zip(rows.Skip(1),(a,b)=>a.Max(x=>x.Bottom)>b.Min(x=>x.Y)).Any(overlap=>overlap))return null;
        return rows.SelectMany(x=>x).ToArray();
    }
    private static Box[]? Columns(Box[] input){
        var ordered=ByX(input).ToArray();double right=ordered[0].Right;var gaps=new List<int>();
        for(int i=1;i<ordered.Length;i++){var b=ordered[i];if(b.X-right>=.08&&i>=3&&ordered.Length-i>=3)gaps.Add(i);right=Math.Max(right,b.Right);}
        if(gaps.Count!=1)return null;
        var left=ByY(ordered.Take(gaps[0])).ToArray();var other=ByY(ordered.Skip(gaps[0])).ToArray();
        static bool Nonoverlap(Box[] v)=>!v.Zip(v.Skip(1),(a,b)=>a.Bottom>b.Y).Any(overlap=>overlap);
        if(!Nonoverlap(left)||!Nonoverlap(other))return null;
        double overlap=Math.Min(left[^1].Bottom,other[^1].Bottom)-Math.Max(left[0].Y,other[0].Y);
        if(overlap<2*Median(input.Select(x=>x.H)))return null;return left.Concat(other).ToArray();
    }
}
