using Godot;
using System.Threading.Tasks;
public partial class CsCaller : Node
{
    [Signal] public delegate void TickEventHandler();
    static readonly StringName SourcePosition = "source_position";
    static readonly StringName RequestAction = "request_action";
    static readonly StringName Dsg47 = "dsg_47";
    public Godot.Collections.Dictionary Run(Node rt, int n)
    {
        var o = new Godot.Collections.Dictionary();
        ulong t = Time.GetTicksUsec(); double acc = 0;
        for (int i = 0; i < n; i++) { acc += rt.Call(SourcePosition).AsVector3().X; rt.Call(RequestAction, 1, true); }
        o["cs_call_gd_us_per_2calls"] = (double)(Time.GetTicksUsec() - t) / n;
        t = Time.GetTicksUsec();
        for (int i = 0; i < n; i++) acc += rt.Get(Dsg47).AsDouble();
        o["cs_get_gd_us"] = (double)(Time.GetTicksUsec() - t) / n;
        var native = new CsRuntime();
        t = Time.GetTicksUsec();
        for (int i = 0; i < n; i++) { acc += native.source_position().X; native.request_action(1, true); }
        o["cs_call_cs_us_per_2calls"] = (double)(Time.GetTicksUsec() - t) / n;
        native.Free();
        o["acc"] = acc;
        return o;
    }
    public async void AwaitLoop(int n) { for (int i = 0; i < n; i++) await ToSignal(this, SignalName.Tick); }
}
public partial class CsRuntime : Node3D
{
    public int counter;
    public Vector3 source_position() => Position;
    public bool request_action(int a, bool b) { counter += a; return b; }
}
