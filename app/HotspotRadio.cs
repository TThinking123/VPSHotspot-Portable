using System;
using System.Collections.Generic;
using System.Collections.Concurrent;
using System.Reflection;
using Windows.Devices.WiFiDirect;
using Windows.Foundation;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading.Tasks;

[assembly: AssemblyTitle("VPSHotspot-Portable Radio Module")]
[assembly: AssemblyProduct("VPSHotspot-Portable")]
[assembly: AssemblyCompany("TThinking123")]
[assembly: AssemblyCopyright("Copyright (c) 2026 TThinking123. Non-Commercial Use Only.")]
[assembly: AssemblyMetadata("OriginFingerprint", "VHP-TThinking123-8B1A3440")]
[assembly: AssemblyMetadata("SourceRepo", "https://github.com/TThinking123/VPSHotspot-Portable")]
[assembly: AssemblyVersion("1.0.0.0")]

public sealed class HotspotRadio : IDisposable {
 public const string OriginFingerprint="VHP-TThinking123-8B1A3440";
 readonly WiFiDirectAdvertisementPublisher publisher=new WiFiDirectAdvertisementPublisher();
 readonly WiFiDirectConnectionListener listener=new WiFiDirectConnectionListener();
 readonly List<IDisposable> peers=new List<IDisposable>();
 public readonly ConcurrentQueue<object> Requests=new ConcurrentQueue<object>();
 readonly TypedEventHandler<WiFiDirectAdvertisementPublisher,WiFiDirectAdvertisementPublisherStatusChangedEventArgs> statusHandler;
 public string LastError {get;private set;}
 public string Status {get{return publisher.Status.ToString();}}
 public HotspotRadio(){
  statusHandler=(sender,args)=>{if(args.Status==WiFiDirectAdvertisementPublisherStatus.Aborted)LastError=args.Error.ToString();};
  publisher.StatusChanged+=statusHandler;
  listener.ConnectionRequested+=Accept;
 }
 void Accept(WiFiDirectConnectionListener sender,WiFiDirectConnectionRequestedEventArgs args){
  try{
   if(Requests.Count<32)Requests.Enqueue(args.GetConnectionRequest());
  }catch(Exception e){LastError=e.Message;}
 }
 public void Start(string ssid,string password){
  publisher.Advertisement.IsAutonomousGroupOwnerEnabled=true;
  publisher.Advertisement.LegacySettings.IsEnabled=true;
  publisher.Advertisement.LegacySettings.Ssid=ssid;
  publisher.Advertisement.LegacySettings.Passphrase.Password=password;
  publisher.Start();
 }
 public void TrackPeer(object peer){lock(peers){peers.Add((IDisposable)peer);}}
 public Task StopAsync(){return Task.Factory.StartNew(()=>Dispose(),TaskCreationOptions.LongRunning);}
 public void Dispose(){
  publisher.Stop();
  lock(peers){foreach(var peer in peers){try{peer.Dispose();}catch{}}peers.Clear();}
  listener.ConnectionRequested-=Accept;
  publisher.StatusChanged-=statusHandler;
  object request;while(Requests.TryDequeue(out request))((IDisposable)request).Dispose();
 }
}
