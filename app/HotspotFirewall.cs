using System;
using System.Runtime.InteropServices;
public static class HotspotFirewall {
 [StructLayout(LayoutKind.Explicit,Size=16)] struct Value { [FieldOffset(0)] public uint type; [FieldOffset(8)] public IntPtr data; }
 [StructLayout(LayoutKind.Sequential)] struct Display { public IntPtr name, description; }
 [StructLayout(LayoutKind.Sequential)] struct Blob { public uint size; public IntPtr data; }
 [StructLayout(LayoutKind.Sequential)] struct Sublayer { public Guid key; public Display display; public uint flags; public IntPtr provider; public Blob data; public ushort weight; }
 [StructLayout(LayoutKind.Sequential)] struct Condition { public Guid key; public uint match; public Value value; }
 [StructLayout(LayoutKind.Explicit,Size=200)] struct Filter {
  [FieldOffset(0)] public Guid key; [FieldOffset(16)] public Display display;
  [FieldOffset(32)] public uint flags; [FieldOffset(64)] public Guid layer;
  [FieldOffset(80)] public Guid sublayer; [FieldOffset(96)] public Value weight;
  [FieldOffset(112)] public uint count; [FieldOffset(120)] public IntPtr conditions;
  [FieldOffset(128)] public uint action;
 }
 [DllImport("fwpuclnt.dll",CharSet=CharSet.Unicode)] static extern uint FwpmEngineOpen0(string server,uint auth,IntPtr identity,IntPtr session,out IntPtr engine);
 [DllImport("fwpuclnt.dll")] static extern uint FwpmEngineClose0(IntPtr engine);
 [DllImport("fwpuclnt.dll")] static extern uint FwpmSubLayerAdd0(IntPtr e,ref Sublayer s,IntPtr sd);
 [DllImport("fwpuclnt.dll")] static extern uint FwpmSubLayerDeleteByKey0(IntPtr e,ref Guid key);
 [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterAdd0(IntPtr e,ref Filter f,IntPtr sd,out ulong id);
 [DllImport("fwpuclnt.dll")] static extern uint FwpmFilterDeleteByKey0(IntPtr e,ref Guid key);
 [DllImport("fwpuclnt.dll")] static extern uint FwpmTransactionBegin0(IntPtr e,uint flags);
 [DllImport("fwpuclnt.dll")] static extern uint FwpmTransactionCommit0(IntPtr e);
 [DllImport("fwpuclnt.dll")] static extern uint FwpmTransactionAbort0(IntPtr e);
 [DllImport("iphlpapi.dll")] static extern uint ConvertInterfaceIndexToLuid(uint index,out ulong luid);
 static readonly Guid sub=new Guid("9c2fa416-c3fb-41d4-934e-4b5672c9c781");
 static Guid Key(int n) {return new Guid("8b1a3440-4bfa-41bf-8d28-"+n.ToString("D12"));}
 static void Check(uint r) {if(r!=0)throw new Exception("WFP error 0x"+r.ToString("X8"));}
 static void Add(IntPtr e,int number,Guid layer,Condition[] conditions) {
  int size=Marshal.SizeOf(typeof(Condition)); IntPtr p=Marshal.AllocHGlobal(size*conditions.Length);
  IntPtr name=Marshal.StringToHGlobalUni("VPS hotspot fail-closed "+number);
  try {
   for(int i=0;i<conditions.Length;i++)Marshal.StructureToPtr(conditions[i],IntPtr.Add(p,i*size),false);
   Filter f=new Filter { key=Key(number),display=new Display{name=name},flags=1,layer=layer,sublayer=sub,
    weight=new Value{type=1,data=new IntPtr(15)},count=(uint)conditions.Length,conditions=p,action=0x1001};
   ulong id; Check(FwpmFilterAdd0(e,ref f,IntPtr.Zero,out id));
  }finally{Marshal.FreeHGlobal(name);Marshal.FreeHGlobal(p);}
 }
 public static void Install(int tunnelIndex,int[] privateIndices) {
  if(IntPtr.Size!=8)throw new Exception("64-bit PowerShell required");
  IntPtr e;Check(FwpmEngineOpen0(null,10,IntPtr.Zero,IntPtr.Zero,out e));
  ulong tunnelLuid;Check(ConvertInterfaceIndexToLuid((uint)tunnelIndex,out tunnelLuid));
  IntPtr luid=Marshal.AllocHGlobal(8);Marshal.WriteInt64(luid,unchecked((long)tunnelLuid));
  IntPtr mask=Marshal.AllocHGlobal(8);IntPtr name=Marshal.StringToHGlobalUni("VPS hotspot isolation");
  bool transaction=false;
  try {
   Check(FwpmTransactionBegin0(e,0));transaction=true;
   for(int i=0;i<32;i++){Guid k=Key(i);FwpmFilterDeleteByKey0(e,ref k);}
   Sublayer s=new Sublayer{key=sub,display=new Display{name=name},flags=1,weight=65500};
   uint result=FwpmSubLayerAdd0(e,ref s,IntPtr.Zero);if(result!=0 && result!=0x80320009)Check(result);
   Marshal.WriteInt32(mask,unchecked((int)0xc0a88900));Marshal.WriteInt32(mask,4,unchecked((int)0xffffff00));
   Add(e,0,new Guid("a82acc24-4ee1-4ee1-b465-fd1d25cb10a4"),new [] {
    new Condition{key=new Guid("ae96897e-2e94-4bc9-b313-b27ee80e574d"),match=0,value=new Value{type=256,data=mask}},
    new Condition{key=new Guid("1076b8a5-6323-4c5e-9810-e8d3fc9e6136"),match=1,value=new Value{type=4,data=luid}} });
   if(privateIndices.Length>14)throw new Exception("Unexpected number of Wi-Fi Direct interfaces");
   for(int i=0;i<privateIndices.Length;i++)Add(e,16+i,new Guid("a82acc24-4ee1-4ee1-b465-fd1d25cb10a4"),new []{
    new Condition{key=new Guid("2311334d-c92d-45bf-9496-edf447820e2d"),match=0,value=new Value{type=3,data=new IntPtr(privateIndices[i])}},
    new Condition{key=new Guid("1076b8a5-6323-4c5e-9810-e8d3fc9e6136"),match=1,value=new Value{type=4,data=luid}} });
   for(int i=0;i<privateIndices.Length;i++)Add(e,i+1,new Guid("7b964818-19c7-493a-b71f-832c3684d28c"),new []{
    new Condition{key=new Guid("2311334d-c92d-45bf-9496-edf447820e2d"),match=0,value=new Value{type=3,data=new IntPtr(privateIndices[i])}}});
   Check(FwpmTransactionCommit0(e));transaction=false;
  } finally {if(transaction)FwpmTransactionAbort0(e);Marshal.FreeHGlobal(mask);Marshal.FreeHGlobal(luid);Marshal.FreeHGlobal(name);FwpmEngineClose0(e);}
 }
 public static void Remove() {
  IntPtr e;Check(FwpmEngineOpen0(null,10,IntPtr.Zero,IntPtr.Zero,out e));
  try{for(int i=0;i<32;i++){Guid k=Key(i);FwpmFilterDeleteByKey0(e,ref k);}Guid sk=sub;FwpmSubLayerDeleteByKey0(e,ref sk);}
  finally{FwpmEngineClose0(e);}
 }
}
