#if UNITY_EDITOR
using System.IO;
using UnityEditor;
using UnityEngine;

/// <summary>
/// Dev helper: enters Play mode on the demo scene, renders one frame to a PNG, exits.
/// State is round-tripped through EditorPrefs so it survives the Play mode domain reload.
/// </summary>
[InitializeOnLoad]
public static class NeuralCloudsCapture
{
    const string PendingKey = "NeuralClouds.Capture.Pending";
    const string PathKey = "NeuralClouds.Capture.Path";
    const string TimeKey = "NeuralClouds.Capture.Time";

    static int s_Frames;
    static RenderTexture s_RT;

    static NeuralCloudsCapture()
    {
        if (EditorPrefs.GetBool(PendingKey, false))
        {
            s_Frames = 0;
            s_RT = null;
            EditorApplication.update -= Tick;
            EditorApplication.update += Tick;
        }
    }

    public static void Run(float time, string relativePath = "Temp/neuralclouds_capture.png", int width = 1280, int height = 720)
    {
        EditorPrefs.SetBool(PendingKey, true);
        EditorPrefs.SetString(PathKey, relativePath);
        EditorPrefs.SetFloat(TimeKey, time);
        EditorPrefs.SetInt("NeuralClouds.Capture.W", width);
        EditorPrefs.SetInt("NeuralClouds.Capture.H", height);
        EditorApplication.EnterPlaymode();
    }

    static void Tick()
    {
        if (!EditorApplication.isPlaying) return;
        if (!EditorPrefs.GetBool(PendingKey, false)) return;
        NeuralCloudsTimeline tl = Object.FindAnyObjectByType<NeuralCloudsTimeline>();
        Camera cam = null;
        if (tl != null)
        {
            tl.play = false;
            tl.time = EditorPrefs.GetFloat(TimeKey, 12.5f);
            cam = tl.targetCamera;
        }
        if (cam == null) cam = Camera.main;
        if (cam == null && Camera.allCameras.Length > 0) cam = Camera.allCameras[0];
        if (cam == null) return;

        int width = EditorPrefs.GetInt("NeuralClouds.Capture.W", 1280);
        int height = EditorPrefs.GetInt("NeuralClouds.Capture.H", 720);

        if (s_Frames == 0)
        {
            s_RT = new RenderTexture(width, height, 24, RenderTextureFormat.ARGB32, RenderTextureReadWrite.sRGB);
            s_RT.Create();
            cam.targetTexture = s_RT;
        }
        s_Frames++;
        // Let the temporal history converge.
        if (s_Frames < 12) return;

        EditorApplication.update -= Tick;
        EditorPrefs.SetBool(PendingKey, false);

        RenderTexture prev = RenderTexture.active;
        RenderTexture.active = s_RT;
        Texture2D tex = new Texture2D(width, height, TextureFormat.RGB24, false);
        tex.ReadPixels(new Rect(0, 0, width, height), 0, 0);
        tex.Apply();
        RenderTexture.active = prev;
        cam.targetTexture = null;
        string full = Path.Combine(Application.dataPath, "..", EditorPrefs.GetString(PathKey, "Temp/neuralclouds_capture.png"));
        full = Path.GetFullPath(full);
        Directory.CreateDirectory(Path.GetDirectoryName(full));
        File.WriteAllBytes(full, tex.EncodeToPNG());
        Object.DestroyImmediate(tex);
        s_RT.Release();
        Object.DestroyImmediate(s_RT);
        s_RT = null;
        Debug.Log("NeuralCloudsCapture saved " + full);
        EditorApplication.isPlaying = false;
    }
}
#endif
