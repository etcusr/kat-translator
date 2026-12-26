using Kat.Core;

internal static class OcrReadingOrderAcceptance
{
    internal static void Run(){
        void Need(bool condition,string message){if(!condition)throw new Exception(message);}
        OcrLine Box(int x,int y,string text)=>new(x,y,x+100,y+30,text);
        var grid=new OcrDocument(new[]{Box(50,50,"A1"),Box(550,50,"B1"),Box(50,150,"A2"),Box(550,150,"B2"),Box(50,250,"A3"),Box(550,250,"B3")});
        var (columns,applied)=OcrReadingLayout.Apply(grid,1000,500,OcrReadingOrder.Columns);
        Need(applied==OcrReadingOrder.Columns&&columns.Lines.Select(l=>l.Text).SequenceEqual(new[]{"A1","A2","A3","B1","B2","B3"}),"Two-column order failed.");
        var reverse=new OcrDocument(columns.Lines.Reverse().ToArray());
        var (table,tabOrder)=OcrReadingLayout.Apply(reverse,1000,500,OcrReadingOrder.Table);
        Need(tabOrder==OcrReadingOrder.Table&&table.Lines.Select(l=>l.Text).SequenceEqual(grid.Lines.Select(l=>l.Text)),"Short two-cell row order failed.");
        var larger=new OcrDocument(Enumerable.Range(0,3).SelectMany(y=>Enumerable.Range(0,3).Select(x=>Box(40+x*300,40+y*100,$"row {y} column {x}"))).Reverse().ToArray());
        var (large,largeMode)=OcrReadingLayout.Apply(larger,1000,500,OcrReadingOrder.Table);
        Need(largeMode==OcrReadingOrder.Table&&large.Lines.SequenceEqual(larger.Lines.Reverse()),"Three-cell table order failed.");
        var ambiguous=new OcrDocument(grid.Lines.Append(Box(320,210,"middle")).ToArray());
        Need(OcrReadingLayout.Apply(ambiguous,1000,500,OcrReadingOrder.Columns).Applied==OcrReadingOrder.Standard,"Ambiguous third column guessed.");
        var rtl=new OcrDocument(grid.Lines.Select((b,i)=>i==0?b with{Text="مرحبا"}:b).ToArray());
        Need(OcrReadingLayout.Apply(rtl,1000,500,OcrReadingOrder.Table).Document==rtl,"RTL layout guessed.");
        var crossing=new OcrDocument(grid.Lines.Select((b,i)=>i==0?b with{Right=620}:b).ToArray());
        Need(OcrReadingLayout.Apply(crossing,1000,500,OcrReadingOrder.Columns).Document==crossing,"Crossing regions guessed.");
        Need(OcrReadingLayout.Apply(grid,1000,500,OcrReadingOrder.Standard).Document==grid&&columns.Lines.ToHashSet().SetEquals(grid.Lines),"Ordinary identity/permutation lost.");
        Console.WriteLine("OCR_READING_LAYOUT_PASS standard identity, exact two-column and two-/three-cell table permutation, ambiguous/RTL/crossing fail closed; no region changed.");
    }
}
