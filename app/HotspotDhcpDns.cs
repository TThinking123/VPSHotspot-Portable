using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;
public sealed class HotspotDhcpDns : IDisposable {
 public static string DnsIPv4="10.203.77.1";
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern IntPtr LoadLibrary(string path);
 [DllImport("WinDivert.dll",CharSet=CharSet.Ansi,SetLastError=true)] static extern IntPtr WinDivertOpen(string filter,int layer,short priority,ulong flags);
 [DllImport("WinDivert.dll",SetLastError=true)] static extern bool WinDivertRecv(IntPtr h,[Out] byte[] packet,uint size,out uint length,[Out] byte[] address);
 [DllImport("WinDivert.dll",SetLastError=true)] static extern bool WinDivertSend(IntPtr h,byte[] packet,uint length,out uint sent,byte[] address);
 [DllImport("WinDivert.dll",SetLastError=true)] static extern bool WinDivertHelperCalcChecksums(byte[] packet,uint length,byte[] address,ulong flags);
 [DllImport("WinDivert.dll",SetLastError=true)] static extern bool WinDivertClose(IntPtr h);
 IntPtr handle=new IntPtr(-1);Thread worker;volatile bool stopping;
 string error;long rewritten;
 public string Error {get{return error;}}
 public long RewrittenReplies {get{return Interlocked.Read(ref rewritten);}}
 static int U16(byte[] b,int p){return (b[p]<<8)|b[p+1];}
 static void Put16(byte[] b,int p,int n){b[p]=(byte)(n>>8);b[p+1]=(byte)n;}
 static void Dns(byte[] b,int p){byte[] address=System.Net.IPAddress.Parse(DnsIPv4).GetAddressBytes();if(address.Length!=4)throw new Exception("IPv4 DNS required");Array.Copy(address,0,b,p,4);}
 public static bool Rewrite(byte[] packet,ref int length){
  if(length<20 || packet.Length<length || (packet[0]>>4)!=4 || packet[9]!=17)return false;
  int ip=(packet[0]&15)*4;if(ip<20 || length<ip+8+240 || (U16(packet,6)&0x3fff)!=0)return false;
  if(U16(packet,ip)!=67 || U16(packet,ip+2)!=68)return false;
  int udp=U16(packet,ip+4),end=ip+udp;if(udp<248 || end>length)return false;
  int bootp=ip+8;
  if(packet[bootp]!=2 || packet[bootp+236]!=99 || packet[bootp+237]!=130 || packet[bootp+238]!=83 || packet[bootp+239]!=99)return false;
  int cursor=bootp+240,finish=-1;bool found=false;
  while(cursor<end){
   int code=packet[cursor++];if(code==0)continue;if(code==255){finish=cursor-1;break;}
   if(cursor>=end)throw new InvalidOperationException("Truncated DHCP option");
   int size=packet[cursor++];if(cursor+size>end)throw new InvalidOperationException("Truncated DHCP option body");
   if(code==6){if(size==0 || size%4!=0)throw new InvalidOperationException("Invalid DHCP DNS option");for(int i=0;i<size;i+=4)Dns(packet,cursor+i);found=true;}
   cursor+=size;
  }
  if(found)return true;
  if(finish<0 || length+6>packet.Length || U16(packet,2)+6>65535)throw new InvalidOperationException("Cannot safely add DHCP DNS option");
  Buffer.BlockCopy(packet,finish,packet,finish+6,length-finish);
  packet[finish]=6;packet[finish+1]=4;Dns(packet,finish+2);
  length+=6;Put16(packet,2,U16(packet,2)+6);Put16(packet,ip+4,udp+6);return true;
 }
 public static void Load(string dll){if(LoadLibrary(dll)==IntPtr.Zero)throw new Win32Exception(Marshal.GetLastWin32Error());}
 public static void CheckDriver(string dll){
  Load(dll);IntPtr h=WinDivertOpen("false",0,0,0);
  if(h==new IntPtr(-1))throw new Win32Exception(Marshal.GetLastWin32Error());WinDivertClose(h);
 }
 public void Start(string dll){
  Load(dll);
  handle=WinDivertOpen("outbound and ip and ip.SrcAddr == 192.168.137.1 and udp.SrcPort == 67 and udp.DstPort == 68",0,0,0);
  if(handle==new IntPtr(-1))throw new Win32Exception(Marshal.GetLastWin32Error());
  worker=new Thread(Run);worker.IsBackground=true;worker.Name="VPS hotspot DHCP DNS";worker.Start();
 }
 void Run(){
  byte[] packet=new byte[65535],address=new byte[80];
  try{while(!stopping){
   uint size;if(!WinDivertRecv(handle,packet,(uint)packet.Length,out size,address)){if(stopping)return;throw new Win32Exception(Marshal.GetLastWin32Error());}
   int length=(int)size;bool changed=Rewrite(packet,ref length);
   if(changed){if(!WinDivertHelperCalcChecksums(packet,(uint)length,address,0))throw new Win32Exception(Marshal.GetLastWin32Error());Interlocked.Increment(ref rewritten);}
   uint sent;if(!WinDivertSend(handle,packet,(uint)length,out sent,address)){if(stopping)return;throw new Win32Exception(Marshal.GetLastWin32Error());}
  }}catch(Exception e){if(!stopping)error=e.Message;}
 }
 public void Dispose(){stopping=true;if(handle!=new IntPtr(-1)){WinDivertClose(handle);handle=new IntPtr(-1);}if(worker!=null)worker.Join(2000);}
 public static void CodecSelfTest(){
  byte[] b=new byte[1024];b[0]=0x45;b[9]=17;Put16(b,20,67);Put16(b,22,68);b[28]=2;b[264]=99;b[265]=130;b[266]=83;b[267]=99;
  b[268]=53;b[269]=1;b[270]=5;b[271]=6;b[272]=8;
  for(int i=273;i<281;i++)b[i]=218;b[281]=255;
  int n=282;Put16(b,2,n);Put16(b,24,n-20);
  if(!Rewrite(b,ref n)||n!=282||b[273]!=10||b[274]!=203||b[275]!=77||b[276]!=1||b[277]!=10)throw new Exception("Existing DNS rewrite test failed");
  b[271]=255;n=272;Put16(b,2,n);Put16(b,24,n-20);
  if(!Rewrite(b,ref n)||n!=278||b[271]!=6||b[272]!=4||b[273]!=10||b[277]!=255||U16(b,24)!=258)throw new Exception("Missing DNS insertion test failed");
 }
}
