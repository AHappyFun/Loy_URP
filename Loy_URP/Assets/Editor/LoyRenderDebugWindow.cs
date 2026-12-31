using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;

internal enum LoyRenderDebugMode
{
    None = 0,
    Albedo = 1,
    Emission = 2,
    GI = 3,
    WorldNormal = 4,
    Smoothness = 5,
    Metallic = 6,
    MaterialAO = 7,
    RealtimeShadow = 8,
    ScreenSpaceAO = 9,
}

[InitializeOnLoad]
internal static class LoyRenderDebugState
{
    internal const string Keyword = "LOY_RENDER_DEBUG";
    internal static readonly int ModeId = Shader.PropertyToID("_LoyRenderDebugMode");

    const string EnabledKey = "Loy.RenderDebug.Enabled";
    const string ModeKey = "Loy.RenderDebug.Mode";

    static LoyRenderDebugState()
    {
        EditorApplication.delayCall += Apply;
    }

    internal static bool Enabled
    {
        get => EditorPrefs.GetBool(EnabledKey, false);
        set
        {
            EditorPrefs.SetBool(EnabledKey, value);
            Apply();
        }
    }

    internal static LoyRenderDebugMode Mode
    {
        get => (LoyRenderDebugMode)EditorPrefs.GetInt(ModeKey, (int)LoyRenderDebugMode.Albedo);
        set
        {
            EditorPrefs.SetInt(ModeKey, (int)value);
            Apply();
        }
    }

    internal static void Apply()
    {
        bool enabled = Enabled && Mode != LoyRenderDebugMode.None;
        if (enabled)
            Shader.EnableKeyword(Keyword);
        else
            Shader.DisableKeyword(Keyword);

        Shader.SetGlobalInteger(ModeId, enabled ? (int)Mode : 0);
        SceneView.RepaintAll();
        UnityEditorInternal.InternalEditorUtility.RepaintAllViews();
    }
}

internal sealed class LoyRenderDebugWindow : EditorWindow
{
    static readonly GUIContent[] ModeLabels =
    {
        new GUIContent("Albedo"),
        new GUIContent("Emission"),
        new GUIContent("GI"),
        new GUIContent("World Normal"),
        new GUIContent("Smoothness"),
        new GUIContent("Metallic"),
        new GUIContent("Material AO"),
        new GUIContent("Realtime Shadow"),
        new GUIContent("Screen Space AO"),
    };

    [MenuItem("Tools/Loy/Rendering Debug")]
    static void Open()
    {
        GetWindow<LoyRenderDebugWindow>("Rendering Debug");
    }

    void OnEnable()
    {
        minSize = new Vector2(330f, 350f);
        LoyRenderDebugState.Apply();
    }

    const string Outdoor = "9fc8755e60adeda4ca53677d3c0584d5";
    const string Indoor = "f8a15f3ade8a46bda8f3e1c9a26e44e8";
    const string SmallOutdoorScene = "dd815e2a105236f48b01f5f2273d1d49";
    const string SponzaScene = "5b30dbd1d5bb6b049b31729205453c69";

    [MenuItem("Tools/Loy/Render Asset/室外")]
    static void UseOutdoor() => SwitchEnvironment(Outdoor, SmallOutdoorScene);

    [MenuItem("Tools/Loy/Render Asset/室内")]
    static void UseIndoor() => SwitchEnvironment(Indoor, SponzaScene);

    [MenuItem("Tools/Loy/Render Asset/室外", true)]
    [MenuItem("Tools/Loy/Render Asset/室内", true)]
    static bool CanSwitch() => !EditorApplication.isPlayingOrWillChangePlaymode;

    static void SwitchEnvironment(string guid, string sceneGuid)
    {
        // 避开 OnGUI，打开场景时 Unity 可能会结束当前 GUI 事件。
        EditorApplication.delayCall += () => OpenEnvironment(guid, sceneGuid);
    }

    static void OpenEnvironment(string guid, string sceneGuid)
    {
        if (!CanSwitch())
            return;
        var pipelinePath = AssetDatabase.GUIDToAssetPath(guid);
        if (AssetDatabase.GetMainAssetTypeAtPath(pipelinePath) != typeof(UniversalRenderPipelineAsset))
        {
            Debug.LogError($"找不到 URP 管线资源，未切换。GUID = {guid}");
            return;
        }
        var path = AssetDatabase.GUIDToAssetPath(sceneGuid);
        if (string.IsNullOrEmpty(path) || !AssetDatabase.LoadAssetAtPath<SceneAsset>(path))
        {
            Debug.LogError($"找不到目标场景，未切换。GUID = {sceneGuid}");
            return;
        }

        // 场景和管线可以单独改变，需分别判断。
        if (SceneManager.GetActiveScene().path != path)
        {
            var scene = SceneManager.GetSceneByPath(path);
            if (scene.isLoaded)
            {
                if (!SceneManager.SetActiveScene(scene))
                    return;
            }
            else
            {
                if (!EditorSceneManager.SaveCurrentModifiedScenesIfUserWantsTo())
                    return;
                scene = EditorSceneManager.OpenScene(path, OpenSceneMode.Single);
                if (!scene.isLoaded)
                    return;
            }
        }

        // 单场景加载可能卸载未被引用的资源，加载完成后再取管线实例。
        var target = AssetDatabase.LoadAssetAtPath<UniversalRenderPipelineAsset>(pipelinePath);
        if (!target)
        {
            Debug.LogError($"场景已打开，但无法加载管线 {pipelinePath}");
            return;
        }
        if (QualitySettings.renderPipeline == target && GraphicsSettings.currentRenderPipeline == target)
            return;

        var settings = AssetDatabase.LoadMainAssetAtPath("ProjectSettings/QualitySettings.asset");
        if (settings)
            Undo.RegisterCompleteObjectUndo(settings, "切换 URP 管线");
        QualitySettings.renderPipeline = target;
        if (settings)
        {
            EditorUtility.SetDirty(settings);
            AssetDatabase.SaveAssetIfDirty(settings);
        }
        EditorApplication.delayCall += () =>
        {
            if (SceneManager.GetActiveScene().path == path && GraphicsSettings.currentRenderPipeline != target)
                Debug.LogError($"管线切换未生效，预期 {pipelinePath}，实际 {GraphicsSettings.currentRenderPipeline}");
        };
        SceneView.RepaintAll();
        foreach (var window in Resources.FindObjectsOfTypeAll<LoyRenderDebugWindow>())
            window.Repaint();
    }

    void OnGUI()
    {
        EditorGUILayout.Space(6f);
        var current = GraphicsSettings.currentRenderPipeline;
        EditorGUILayout.LabelField($"当前管线  {(current ? current.name : "Built-in")}", EditorStyles.boldLabel);
        using (new EditorGUI.DisabledScope(!CanSwitch()))
        using (new EditorGUILayout.HorizontalScope())
        {
            if (GUILayout.Button("室外"))
                UseOutdoor();
            if (GUILayout.Button("室内"))
                UseIndoor();
        }
        EditorGUILayout.Space(8f);
        EditorGUILayout.LabelField("Loy Rendering Debug", EditorStyles.boldLabel);
        EditorGUILayout.HelpBox(
            "开启后使用一套 Debug Shader 变体，视图类型由全局整数动态切换。会同时影响 Scene View 和 Game View。",
            MessageType.Info);

        EditorGUI.BeginChangeCheck();
        bool enabled = EditorGUILayout.ToggleLeft("Enable Rendering Debug", LoyRenderDebugState.Enabled);
        if (EditorGUI.EndChangeCheck())
            LoyRenderDebugState.Enabled = enabled;

        EditorGUILayout.Space(6f);
        using (new EditorGUI.DisabledScope(!enabled))
        {
            int selected = Mathf.Max(0, (int)LoyRenderDebugState.Mode - 1);
            EditorGUI.BeginChangeCheck();
            selected = GUILayout.SelectionGrid(selected, ModeLabels, 2, EditorStyles.miniButton);
            if (EditorGUI.EndChangeCheck())
                LoyRenderDebugState.Mode = (LoyRenderDebugMode)(selected + 1);
        }

        EditorGUILayout.Space(8f);
        EditorGUILayout.LabelField(
            $"_LoyRenderDebugMode = {(LoyRenderDebugState.Enabled ? (int)LoyRenderDebugState.Mode : 0)}",
            EditorStyles.miniLabel);
        EditorGUILayout.HelpBox(
            "支持：Loy/DeferredLit、Loy/ToonLit、Loy/TerrainDeferredLit、Loy/VegetationGrass、Loy/WaterTransparent。\n" +
            "GI 显示材质 BRDF 处理后的间接光；Material AO 来自材质贴图，Screen Space AO 来自 URP SSAO。",
            MessageType.None);
    }
}
