using System;
using System.Linq;
using System.Text;
using FlorestPrintAgent.Core.Jobs;
using Xunit;
namespace FlorestPrintAgent.Tests
{
 public class ReadabilityAndCutTests
 {
  [Fact]
  public void DefaultFontGrowsThirtyPercentWithoutChangingPaperWidth()
  {
   TicketLayout layout=TicketLayout.Default().Normalized();
   Assert.Equal(1.30,layout.FontScale,5);
   Assert.Equal(48,layout.Columns);
   Assert.True(layout.Darken);
   if(OperatingSystem.IsWindows()) Assert.Equal(34.32f,MontserratRaster.FontPixels*(float)layout.FontScale,3);
  }
  [Fact]
  public void EveryCopyContainsItsOwnFullCut()
  {
   var data=new TicketData{Tipo=TicketKinds.Recibo,Empresa="Casarão da Fumaça"};
   byte[] one=TicketBuilder.BuildText(data,TicketLayout.Default());
   byte[] cut={0x1D,0x56,0x41,0};
   Assert.Equal(cut,one.TakeLast(4));
   byte[] both=one.Concat(one).ToArray();
   Assert.Equal(2,Enumerable.Range(0,both.Length-3).Count(i=>both.Skip(i).Take(4).SequenceEqual(cut)));
   var partial=new TicketLayout{FullCut=false};
   Assert.Equal(new byte[]{0x1D,0x56,0x42,0},TicketBuilder.BuildText(data,partial).TakeLast(4));
  }
  [Fact]
  public void StrongerRasterIncreasesBlackPixelsWithoutChangingDocument()
  {
   if(!OperatingSystem.IsWindows())return;
   Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
   var text=Encoding.GetEncoding(860).GetBytes("Casarão da Fumaça\n");
   byte[] normal=MontserratRaster.Render(text,new TicketLayout{Darken=false});
   byte[] stronger=MontserratRaster.Render(text,new TicketLayout{Darken=true});
   Assert.Equal(normal.Length,stronger.Length);
   Assert.True(stronger.Skip(8).Sum(b=>System.Numerics.BitOperations.PopCount((uint)b))>normal.Skip(8).Sum(b=>System.Numerics.BitOperations.PopCount((uint)b)));
  }
  [Fact]
  public void InvalidScaleIsNormalized()
  {
   Assert.Equal(1.30,new TicketLayout{FontScale=double.NaN}.Normalized().FontScale);
   Assert.Equal(2.0,new TicketLayout{FontScale=5}.Normalized().FontScale);
   Assert.Equal(0.5,new TicketLayout{FontScale=0}.Normalized().FontScale);
  }
 }
}
