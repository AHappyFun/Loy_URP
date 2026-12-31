using UnityEngine;

/// <summary>
/// Per-frame pose / lighting shared between NeuralCloudsTimeline and NeuralCloudsRenderFeature.
/// The feature only draws when <see cref="active"/> is true, so adding the renderer feature
/// does not affect scenes without a NeuralCloudsTimeline component.
/// </summary>
public static class NeuralCloudsState
{
    public static bool active;
    public static Vector3 origin;
    public static Vector3 camR, camU, camF;
    public static float focal = 1f;
    public static Vector3 sun = new Vector3(0f, 1f, 0f);
    public static float dusk;
    public static float warmth;
    public static float time;
    public static float stepScale = 0.53f;
    public static bool still;
    public static int probesIndex;
    public static bool customSun;
    public static float split;
    public static int resetToken;
}
