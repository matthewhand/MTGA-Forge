using System;
using System.Linq;
using Mono.Cecil;
using Mono.Cecil.Cil;

/// <summary>Show local art for the existing Forge Discord record and retain the native carousel controls.</summary>
static class HomeCarouselPatch
{
    const string ItemType = "Wotc.Mtga.Network.ServiceWrappers.Client_CarouselItem";
    const string PayloadType = "AssetLookupTree.Payloads.Carousel.CarouselPayload";
    const string EventItemType = "Core.Meta.MainNavigation.Profile.StoreEventCarouselItem";

    public static void Apply(ModuleDefinition core, ModuleDefinition bridge)
    {
        var view = core.GetType("HomeCarouselController");
        var method = view.Methods.Single(m => m.Name == "UpdateCurrentItem" && !m.IsStatic && m.Parameters.Count == 0);
        var body = method.Body;
        var code = body.Instructions;
        var item = body.Variables.Single(v => v.VariableType.FullName == ItemType);
        var payload = body.Variables.Single(v => v.VariableType.FullName == PayloadType);
        var prefabCheck = code.Single(i => IsCall(i, PayloadType, "get_IsPrefabBased", "System.Boolean"));
        var start = prefabCheck.Previous;
        if (!Loads(start, payload) || prefabCheck.Next.OpCode.FlowControl != FlowControl.Cond_Branch ||
            body.HasExceptionHandlers || code.Any(i => i.Operand is Instruction target && target == start ||
                                                       i.Operand is Instruction[] targets && targets.Contains(start)))
            throw new InvalidOperationException("The Home carousel image dispatch changed shape.");

        var join = code.Where(i => i.OpCode == OpCodes.Br || i.OpCode == OpCodes.Br_S)
            .Select(i => (Instruction)i.Operand)
            .Distinct()
            .Single(i => Loads(i, item) && i.Next.OpCode == OpCodes.Isinst &&
                i.Next.Operand is TypeReference t && t.FullName == EventItemType);
        var assetKey = Getter("get_AssetTreeItem");
        var titleKey = Getter("get_TitleKey");
        var fields = new[]
        {
            Field("_imagesContainer", "UnityEngine.GameObject"),
            Field("_prefabAnchor", "UnityEngine.Transform"),
            Field("MainImage", "UnityEngine.UI.Image"),
            Field("FrameBreakImage", "UnityEngine.UI.Image"),
            Field("FrameBreakBackgroundImage", "UnityEngine.UI.Image"),
        };
        var replace = bridge.GetType("ForgeBridge.ProjectTileArt").Methods.Single(m => m.Name == "ApplyCarousel");
        var il = body.GetILProcessor();

        il.InsertBefore(start, il.Create(OpCodes.Ldloc, item));
        il.InsertBefore(start, il.Create(OpCodes.Callvirt, assetKey));
        il.InsertBefore(start, il.Create(OpCodes.Ldloc, item));
        il.InsertBefore(start, il.Create(OpCodes.Callvirt, titleKey));
        foreach (var field in fields)
        {
            il.InsertBefore(start, il.Create(OpCodes.Ldarg_0));
            il.InsertBefore(start, il.Create(OpCodes.Ldfld, field));
        }
        il.InsertBefore(start, il.Create(OpCodes.Call, core.ImportReference(replace)));
        il.InsertBefore(start, il.Create(OpCodes.Brtrue, join));
        Console.WriteLine("patched HomeCarouselController.UpdateCurrentItem -> ForgeBridge.ProjectTileArt.ApplyCarousel");

        MethodReference Getter(string name) => (MethodReference)code.First(i => IsCall(i, ItemType, name, "System.String")).Operand;
        FieldDefinition Field(string name, string type) =>
            view.Fields.Single(f => f.Name == name && !f.IsStatic && f.FieldType.FullName == type);
    }

    static bool IsCall(Instruction i, string type, string name, string result) =>
        (i.OpCode == OpCodes.Call || i.OpCode == OpCodes.Callvirt) && i.Operand is MethodReference m &&
        m.DeclaringType.FullName == type && m.Name == name && m.ReturnType.FullName == result && m.Parameters.Count == 0;

    static bool Loads(Instruction i, VariableDefinition local) =>
        i != null && ((i.OpCode == OpCodes.Ldloc || i.OpCode == OpCodes.Ldloc_S) && i.Operand == local ||
           i.OpCode == OpCodes.Ldloc_0 && local.Index == 0 || i.OpCode == OpCodes.Ldloc_1 && local.Index == 1 ||
           i.OpCode == OpCodes.Ldloc_2 && local.Index == 2 || i.OpCode == OpCodes.Ldloc_3 && local.Index == 3);
}
