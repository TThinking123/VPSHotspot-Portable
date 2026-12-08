using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
[ComImport,Guid("C08956A2-1CD3-11D1-B1C5-00805FC1270E"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IHotspotConnectionManager { void EnumConnections(uint flags,out IHotspotConnectionEnumerator result); }
[ComImport,Guid("C08956A0-1CD3-11D1-B1C5-00805FC1270E"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IHotspotConnectionEnumerator {
 [PreserveSig] int Next(uint count,[MarshalAs(UnmanagedType.IUnknown)] out object connection,out uint fetched);
 void Skip(uint count);void Reset();void Clone(out IHotspotConnectionEnumerator copy);
}
public static class HotspotConnections {
 public static object[] All() {
  var manager=(IHotspotConnectionManager)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("BA126AD1-2166-11D1-B1D0-00805FC1270E")));
  var result=new List<object>();
  try {
   for(uint flags=0;flags<=1;flags++) {
    IHotspotConnectionEnumerator items;
    try {manager.EnumConnections(flags,out items);}catch(COMException){if(flags==1)continue;throw;}
    try {object item;uint fetched;while(items.Next(1,out item,out fetched)==0 && fetched==1)result.Add(item);}
    finally{Marshal.ReleaseComObject(items);}
   }
  }finally{Marshal.ReleaseComObject(manager);}
  return result.ToArray();
 }
}
