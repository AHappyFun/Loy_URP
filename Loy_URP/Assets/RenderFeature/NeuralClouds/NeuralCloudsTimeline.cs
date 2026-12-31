using UnityEngine;

/// <summary>
/// Drives the Neural Clouds demo camera path, sun direction and shared state.
/// Ported from neural-clouds site/flight.js and renderer.js. Only standard (pre-baked) sun
/// presets are supported; the original custom (moving) sun needs the runtime sun volume bake.
/// </summary>
[ExecuteAlways]
public class NeuralCloudsTimeline : MonoBehaviour
{
    public Camera targetCamera;
    [Tooltip("Play the 30 s flight. When disabled, scrub with Time.")]
    public bool play = false;
    [Range(0f, 30f)] public float time = 12.5f;
    public bool loop = true;
    [Range(0.1f, 1.6f)] public float stepScale = 0.53f;
    [Tooltip("Allow the custom (dawn / moving sunset) sun. Requires the runtime sun volume, currently disabled.")]
    public bool allowCustomSun = false;
    [Tooltip("Drive the camera transform along the timeline path. Disable to look around freely with this camera.")]
    public bool driveCamera = true;

    const float Duration = 30f;

    static readonly string[] ShotNames = { "First light", "Cloud passage", "Light scattering", "Open water", "Sunset", "Last light" };
    static readonly float[] ShotStart = { 0f, 5f, 10f, 15f, 20f, 24f };
    static readonly float[] ShotEnd = { 5f, 10f, 15f, 20f, 24f, 30f };
    static readonly string[] ShotImage = { "dawn", "passage", "scatter", "water", "silver", "crest" };
    // Daylight and evening sun directions with a pre-baked probes volume.
    static readonly Vector3[] Sunlight =
    {
        new Vector3(-0.72f, 0.57f, Mathf.Sqrt(1f - 0.72f * 0.72f - 0.57f * 0.57f)),
        new Vector3(0.13f, 0.185f, Mathf.Sqrt(1f - 0.13f * 0.13f - 0.185f * 0.185f)),
    };

    float m_LastTime = -100f;
    int m_LastShot = -1;

    void OnEnable()
    {
        NeuralCloudsResources.EnsureLoaded();
    }

    void OnDisable()
    {
        NeuralCloudsState.active = false;
    }

    void Update()
    {
        Camera cam = targetCamera != null ? targetCamera : GetComponent<Camera>();
        if (cam == null) cam = Camera.main;
        if (cam == null) return;
        targetCamera = cam;

        if (Application.isPlaying && play)
        {
            time += Time.deltaTime;
            if (time >= Duration) time = loop ? 0f : Duration;
        }

        float aspect = cam.aspect;
        Pose pose = PathAt(time, aspect);

        int shot = ShotAt(time);
        if (shot != m_LastShot || Mathf.Abs(time - m_LastTime) > 0.25f)
            NeuralCloudsState.resetToken++;
        m_LastShot = shot;
        m_LastTime = time;

        bool customSun = pose.hasSun && allowCustomSun;
        int probesIndex = pose.dusk > 0.5f ? 1 : 0;
        Vector3 sun = customSun ? pose.sun : Sunlight[probesIndex];
        sun.Normalize();

        Basis(pose.yaw, pose.pitch, pose.fov, out Vector3 R, out Vector3 U, out Vector3 F, out float focal);

        NeuralCloudsState.active = true;
        NeuralCloudsState.origin = pose.origin;
        NeuralCloudsState.camR = R;
        NeuralCloudsState.camU = U;
        NeuralCloudsState.camF = F;
        NeuralCloudsState.focal = focal;
        NeuralCloudsState.sun = sun;
        NeuralCloudsState.dusk = pose.dusk;
        NeuralCloudsState.warmth = customSun ? pose.warmth : pose.dusk;
        NeuralCloudsState.time = time;
        NeuralCloudsState.stepScale = stepScale;
        NeuralCloudsState.still = !play;
        NeuralCloudsState.probesIndex = probesIndex;
        NeuralCloudsState.customSun = customSun;
        NeuralCloudsState.split = 0f;

        // Path mode drives the camera; otherwise the feature renders from the camera's own transform.
        if (driveCamera)
        {
            cam.transform.position = pose.origin;
            cam.transform.rotation = Quaternion.LookRotation(new Vector3(F.x, F.y, F.z).normalized, Vector3.up);
            cam.fieldOfView = pose.fov;
        }

        NeuralCloudsResources.EnsureSeaShadow(probesIndex, sun);
    }

    struct Pose
    {
        public Vector3 origin;
        public float yaw, pitch, fov, dusk, warmth;
        public bool hasSun;
        public Vector3 sun;
    }

    static int ShotAt(float t)
    {
        for (int i = ShotStart.Length - 1; i >= 0; i--)
        {
            if (ShotStart[i] <= t) return i;
        }
        return 0;
    }

    static float Clamp01(float v) => Mathf.Clamp01(v);
    static float Smooth(float t) { t = Mathf.Clamp01(t); return t * t * (3f - 2f * t); }
    static float Mix(float a, float b, float t) => a + (b - a) * t;

    Pose PathAt(float t, float aspect)
    {
        t = Mathf.Clamp(t, 0f, Duration);
        int shot = ShotAt(t);
        float u = (t - ShotStart[shot]) / (ShotEnd[shot] - ShotStart[shot]);
        float phone = 1f - Smooth(Clamp01((aspect - 0.55f) / 0.82f));
        string image = ShotImage[shot];

        float x, y, z, yaw, pitch, fov;
        switch (image)
        {
            case "dawn":
                // Move left as well as panning. Rotation alone cannot uncover the sun.
                x = Mix(5540f, 4376f, u);
                y = Mix(1600f, 1795f, u);
                z = Mix(80f, 250f, u);
                yaw = Mix(18.37f, 16.75f, u);
                pitch = 8.25f;
                fov = 50f;
                break;
            case "passage":
                // Follow the opening between the two banks just above the cloud bases.
                x = Mix(4150f, 4378f, u);
                y = Mix(1180f, 1330f, u);
                z = Mix(920f, 3440f, u);
                yaw = Mix(-1.5f, -2.4f, u);
                pitch = 8f;
                fov = 58f;
                break;
            case "scatter":
                x = Mix(4460f, 4930f, u);
                y = 1810f + 100f * u;
                z = 1070f + 410f * u;
                yaw = Mix(23f, 20f, u);
                pitch = 6f;
                fov = 56f;
                break;
            case "water":
                x = Mix(5200f, 3980f, u);
                y = 2580f + 200f * u;
                z = Mix(10460f, 10980f, u);
                yaw = -63f + 3f * u;
                pitch = -28f + 19f * u;
                fov = 55f;
                break;
            case "silver":
                // Lock the camera. Parallax would disguise the travel of the shadows.
                x = 4430f;
                y = 1770f + 95f * phone;
                z = -1540f;
                yaw = 3f + 1.7f * phone;
                pitch = 2f + 2.6f * phone;
                fov = 47f + 10f * phone;
                break;
            default: // crest
                x = 6440f - 87f * u;
                y = 2910f + 1090f * u;
                z = 3590f + 405f * u;
                yaw = 9f;
                pitch = 19f - 14f * u;
                fov = 55f;
                break;
        }

        Pose pose = new Pose
        {
            origin = new Vector3(x, y, z),
            yaw = yaw,
            pitch = pitch,
            fov = fov + phone * 15f,
            dusk = (image == "dawn" || image == "crest") ? 1f : 0f,
            warmth = 0f,
        };

        if (image == "dawn" || image == "silver")
        {
            bool dawn = image == "dawn";
            float elevation = ((dawn ? 7.7f : Mix(46f, 11f, u)) * Mathf.PI) / 180f;
            float azimuth = ((dawn ? 15.45f : Mix(-116f, -97f, u)) * Mathf.PI) / 180f;
            pose.hasSun = true;
            pose.sun = new Vector3(
                Mathf.Sin(azimuth) * Mathf.Cos(elevation),
                Mathf.Sin(elevation),
                Mathf.Cos(azimuth) * Mathf.Cos(elevation));
            pose.warmth = dawn ? 0.45f : Mathf.Pow(Mathf.Max(0f, u), 2.55f);
        }
        return pose;
    }

    static void Basis(float yaw, float pitch, float fov, out Vector3 r, out Vector3 u, out Vector3 f, out float focal)
    {
        float a = yaw * Mathf.Deg2Rad;
        float b = pitch * Mathf.Deg2Rad;
        float fo = 0.5f / Mathf.Tan(fov * Mathf.Deg2Rad * 0.5f);
        focal = fo;
        r = new Vector3(Mathf.Cos(a), 0f, -Mathf.Sin(a));
        u = new Vector3(-Mathf.Sin(a) * Mathf.Sin(b), Mathf.Cos(b), -Mathf.Cos(a) * Mathf.Sin(b));
        f = fo * new Vector3(Mathf.Sin(a) * Mathf.Cos(b), Mathf.Sin(b), Mathf.Cos(a) * Mathf.Cos(b));
    }
}
