using System;
using System.Net;
using System.Net.Sockets;
using System.Net.Security;
using System.IO;
using System.Text;
using System.Collections.Generic;
public static class HotspotChannel {
 public static string LocalIPv4="10.203.77.2", ResolverIPv4="10.203.77.1";
 static Socket Bound(int index,SocketType type,ProtocolType protocol,int timeout){
  var s=new Socket(AddressFamily.InterNetwork,type,protocol);
  s.SendTimeout=timeout;s.ReceiveTimeout=timeout;
  s.SetSocketOption(SocketOptionLevel.IP,(SocketOptionName)31,IPAddress.HostToNetworkOrder(index));
  s.Bind(new IPEndPoint(IPAddress.Parse(LocalIPv4),0));return s;
 }
 static int U16(byte[] b,int p){if(p+2>b.Length)throw new IOException("Truncated DNS response");return (b[p]<<8)|b[p+1];}
 static int SkipName(byte[] b,int p){
  for(int i=0;i<128;i++){
   if(p>=b.Length)throw new IOException("Invalid DNS name");int n=b[p++];
   if(n==0)return p;if((n&192)==192){if(p>=b.Length)throw new IOException("Invalid DNS pointer");return p+1;}
   if(n>63 || p+n>b.Length)throw new IOException("Invalid DNS label");p+=n;
  }throw new IOException("DNS name too long");
 }
 public static string[] DnsA(int index,string host,int timeout){
  byte[] id=new byte[2];using(var r=System.Security.Cryptography.RandomNumberGenerator.Create())r.GetBytes(id);
  var q=new List<byte>(new byte[]{id[0],id[1],1,0,0,1,0,0,0,0,0,0});
  foreach(string label in host.Split('.')){byte[] v=Encoding.ASCII.GetBytes(label);q.Add((byte)v.Length);q.AddRange(v);}
  q.AddRange(new byte[]{0,0,1,0,1});
  using(var s=Bound(index,SocketType.Dgram,ProtocolType.Udp,timeout)){
   s.Connect(new IPEndPoint(IPAddress.Parse(ResolverIPv4),53));s.Send(q.ToArray());
   byte[] data=new byte[4096];int count=s.Receive(data);Array.Resize(ref data,count);
   if(count<12 || data[0]!=id[0] || data[1]!=id[1] || (data[2]&128)==0)throw new IOException("Invalid DNS response");
   if((data[3]&15)!=0)throw new IOException("VPS DNS response code "+(data[3]&15));
   int p=12;for(int i=0;i<U16(data,4);i++)p=SkipName(data,p)+4;
   var ips=new List<string>();
   for(int i=0;i<U16(data,6);i++){
    p=SkipName(data,p);int type=U16(data,p),cls=U16(data,p+2),len=U16(data,p+8);p+=10;
    if(p+len>data.Length)throw new IOException("Truncated DNS answer");
    if(type==1 && cls==1 && len==4){byte[] ip=new byte[4];Array.Copy(data,p,ip,0,4);string value=new IPAddress(ip).ToString();if(!ips.Contains(value))ips.Add(value);}p+=len;
   }
   if(ips.Count==0)throw new IOException("VPS DNS returned no IPv4 addresses");return ips.ToArray();
  }
 }
 public static string PublicIPv4(int index,string ip,string host,int timeout){
  using(var s=Bound(index,SocketType.Stream,ProtocolType.Tcp,timeout)){
   var ar=s.BeginConnect(IPAddress.Parse(ip),443,null,null);
   try{if(!ar.AsyncWaitHandle.WaitOne(timeout))throw new TimeoutException("TCP connect timeout: "+host+" via "+ip);s.EndConnect(ar);}
   finally{ar.AsyncWaitHandle.Close();}
   using(var tls=new SslStream(new NetworkStream(s,false),false)){
    tls.ReadTimeout=timeout;tls.WriteTimeout=timeout;
    var auth=tls.AuthenticateAsClientAsync(host);if(!auth.Wait(timeout))throw new TimeoutException("TLS handshake timeout: "+host);
    byte[] q=Encoding.ASCII.GetBytes("GET / HTTP/1.0\r\nHost: "+host+"\r\nAccept: text/plain\r\nConnection: close\r\n\r\n");tls.Write(q,0,q.Length);
    string response;using(var reader=new StreamReader(tls))response=reader.ReadToEnd();
    int end=response.IndexOf("\r\n\r\n");if(end<0 || !response.Substring(0,response.IndexOf("\r\n")).Contains(" 200 "))throw new IOException("Non-200 response: "+host);
    IPAddress address;string body=response.Substring(end+4).Trim();
    if(!IPAddress.TryParse(body,out address)||address.AddressFamily!=AddressFamily.InterNetwork)throw new IOException("Response is not a plain IPv4: "+host);
    return address.ToString();
   }
  }
 }
}
