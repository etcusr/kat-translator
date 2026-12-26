using System.Security.Cryptography;
using System.Text.Json;
using Kat.Core;

// Fixture signer and public-key-only build tool. No production key provisioning/export.
if(args.Length>0&&args[0]=="build"){DirectBuilder.Run(args[1..]);return;}
const string FixtureKey="Kat.DirectPreview.IsolatedTest.20261226";
if(args.Length==2&&args[0]=="fixture-key") {
 if(!OperatingSystem.IsWindows())throw new PlatformNotSupportedException();
 if(CngKey.Exists(FixtureKey))throw new InvalidOperationException("Fixture key already exists.");
 using var k=CngKey.Create(CngAlgorithm.ECDsaP256,FixtureKey,new CngKeyCreationParameters{ExportPolicy=CngExportPolicies.None,KeyUsage=CngKeyUsages.Signing});
 using var e=new ECDsaCng(k);File.WriteAllText(args[1],Convert.ToBase64String(e.ExportSubjectPublicKeyInfo()));Console.WriteLine("FIXTURE_PUBLIC_PIN_READY");return;
}
if(args.Length==1&&args[0]=="fixture-cleanup"){
 if(!OperatingSystem.IsWindows())throw new PlatformNotSupportedException();
 if(CngKey.Exists(FixtureKey)){using var k=CngKey.Open(FixtureKey);k.Delete();}Console.WriteLine("FIXTURE_KEY_REMOVED");return;
}
if(args.Length==6&&args[0]=="sign-fixture"){
 if(!OperatingSystem.IsWindows())throw new PlatformNotSupportedException();
 string arch=args[1];var v=Version.Parse(args[2]);string file=Path.GetFullPath(args[3]),output=Path.GetFullPath(args[4]);
 if(args[5]!="isolated-only"||!DirectUpdateChannel.Supported(arch)||v.Major!=0||v.Minor!=0||v.Build!=0)throw new InvalidDataException("Fixture only.");
 using var k=CngKey.Open(FixtureKey);using var e=new ECDsaCng(k);
 var payload=JsonSerializer.SerializeToUtf8Bytes(new{schema=1,channel="preview",platform="windows-win32-preview",package="KatTranslator.DirectPreview.IsolatedTest",publisher=DirectUpdateChannel.FixturePublisher,architecture=arch,version=v.ToString(3),build=v.Revision,minWindowsBuild=19041,size=new FileInfo(file).Length,sha256=Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(file))).ToLowerInvariant(),url=DirectUpdateChannel.Asset(v,arch).AbsoluteUri,notes=new{en="Isolated update acceptance. Synthetic data only.",ru="Изолированная проверка обновления."}});
 var envelope=JsonSerializer.SerializeToUtf8Bytes(new{payload=Convert.ToBase64String(payload),signature=Convert.ToBase64String(e.SignData(payload,HashAlgorithmName.SHA256,DSASignatureFormat.IeeeP1363FixedFieldConcatenation))});
 Directory.CreateDirectory(Path.GetDirectoryName(output)!);File.WriteAllBytes(output,envelope);Console.WriteLine("FIXTURE_FEED_SIGNED "+v+" "+arch);return;
}
if(args.Length==1&&args[0]=="test") {await DirectTests.Run();return;}
throw new ArgumentException("fixture-key public-pin-file | fixture-cleanup | sign-fixture arch 0.0.0.build installer feed isolated-only | test");
