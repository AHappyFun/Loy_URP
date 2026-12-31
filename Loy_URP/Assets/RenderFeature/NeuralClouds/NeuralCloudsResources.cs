using UnityEngine;
using UnityEngine.Experimental.Rendering;
using UnityEngine.Rendering;

/// <summary>
/// Loads the Neural Clouds volumes shipped from the reference project
/// (kylemcdonald/neural-clouds) and builds the runtime helper textures.
/// </summary>
public static class NeuralCloudsResources
{
    static bool s_Loaded;
    static Texture3D s_Field, s_Fine, s_Probes0, s_Probes1, s_Shape;
    static Texture2D s_NoiseMap;
    static Material s_SunMaterial;
    static readonly RenderTexture[] s_SeaShadow = new RenderTexture[2];
    static readonly Vector3[] s_SeaShadowSun = new Vector3[2];
    static readonly bool[] s_SeaShadowValid = new bool[2];

    public static Texture3D Field => s_Field;
    public static Texture3D Fine => s_Fine;
    public static Texture3D Shape => s_Shape;
    public static Texture2D NoiseMap => s_NoiseMap;

    public static Texture3D Probes(int index)
    {
        EnsureLoaded();
        return index == 1 ? s_Probes1 : s_Probes0;
    }

    public static void EnsureLoaded(Shader sunShader = null)
    {
        // Runtime-created textures die on domain reload; rebuild if the static state survived.
        if (s_Loaded && s_Field != null && s_Fine != null && s_Probes0 != null &&
            s_Probes1 != null && s_Shape != null && s_NoiseMap != null)
            return;
        s_Loaded = true;
        for (int i = 0; i < s_SeaShadowValid.Length; i++) s_SeaShadowValid[i] = false;

        s_Field = LoadVolume("NeuralClouds/cloud", 384, 128, 384, false);
        s_Fine = LoadVolume("NeuralClouds/detail", 96, 96, 96, false);
        s_Probes0 = LoadVolume("NeuralClouds/probes0", 192, 64, 192, true);
        s_Probes1 = LoadVolume("NeuralClouds/probes1", 192, 64, 192, true);
        s_Shape = LoadVolume("NeuralClouds/shape", 192, 64, 192, true);
        s_NoiseMap = BuildNoiseMap();

        if (sunShader == null) sunShader = Shader.Find("Hidden/NeuralClouds/Sun");
        if (sunShader != null)
        {
            if (s_SunMaterial == null)
                s_SunMaterial = new Material(sunShader) { hideFlags = HideFlags.HideAndDontSave };
        }
        else
        {
            Debug.LogError("NeuralClouds: sun shader not found.");
        }
    }

    static Texture3D LoadVolume(string path, int w, int h, int d, bool rgba)
    {
        TextAsset asset = Resources.Load<TextAsset>(path);
        if (asset == null)
        {
            Debug.LogError("NeuralClouds: missing volume resource '" + path + "'.");
            return null;
        }
        Texture3D texture = rgba
            ? new Texture3D(w, h, d, TextureFormat.RGBA32, false, true)
            : new Texture3D(w, h, d, TextureFormat.R8, false, true);
        texture.name = path;
        texture.wrapMode = TextureWrapMode.Repeat;
        texture.filterMode = FilterMode.Bilinear;
        texture.SetPixelData(asset.bytes, 0);
        texture.Apply(false, false);
        return texture;
    }

    // Same LCG as the WebGL demo's 256x256 noise lookup table.
    static Texture2D BuildNoiseMap()
    {
        const int size = 256;
        byte[] data = new byte[size * size];
        int seed = 11456;
        for (int i = 0; i < data.Length; i++)
        {
            unchecked { seed = seed * 1664525 + 1013904223; }
            data[i] = (byte)((uint)seed >> 24);
        }
        Texture2D texture = new Texture2D(size, size, TextureFormat.R8, false, true);
        texture.name = "NeuralCloudsNoiseMap";
        texture.wrapMode = TextureWrapMode.Repeat;
        texture.filterMode = FilterMode.Bilinear;
        texture.SetPixelData(data, 0);
        texture.Apply(false, false);
        return texture;
    }

    /// <summary>
    /// Traces the sun visibility over the sea for the given sun direction (as the original sun.glsl does).
    /// Result is a RG8 texture with mip chain. Cached per sun direction.
    /// </summary>
    public static RenderTexture EnsureSeaShadow(int probesIndex, Vector3 sun)
    {
        EnsureLoaded();
        int idx = probesIndex == 1 ? 1 : 0;
        if (s_SeaShadow[idx] != null && s_SeaShadowValid[idx] && Vector3.Distance(s_SeaShadowSun[idx], sun) < 1e-4f)
            return s_SeaShadow[idx];

        if (s_SunMaterial == null) return null;

        if (s_SeaShadow[idx] == null)
        {
            RenderTextureDescriptor desc = new RenderTextureDescriptor(768, 768)
            {
                graphicsFormat = GraphicsFormat.R8G8_UNorm,
                depthBufferBits = 0,
                useMipMap = true,
                autoGenerateMips = false,
                msaaSamples = 1,
            };
            RenderTexture rt = new RenderTexture(desc)
            {
                name = "_NeuralCloudsSeaShadow" + idx,
                wrapMode = TextureWrapMode.Repeat,
                filterMode = FilterMode.Trilinear,
            };
            rt.Create();
            s_SeaShadow[idx] = rt;
        }

        s_SunMaterial.SetTexture("_NC_Field", s_Field);
        s_SunMaterial.SetTexture("_NC_Probes", Probes(idx));
        s_SunMaterial.SetVector("_NC_Sun", sun);
        s_SunMaterial.SetFloat("_NC_Extent", 768f);
        s_SunMaterial.SetFloat("_NC_StrideMeters", 32f);
        s_SunMaterial.SetFloat("_NC_Altitude", 0f);

        CommandBuffer cmd = new CommandBuffer { name = "NeuralCloudsSeaShadow" };
        cmd.SetRenderTarget(s_SeaShadow[idx]);
        cmd.SetViewport(new Rect(0f, 0f, 768f, 768f));
        cmd.DrawProcedural(Matrix4x4.identity, s_SunMaterial, 0, MeshTopology.Triangles, 3, 1);
        cmd.GenerateMips(s_SeaShadow[idx]);
        Graphics.ExecuteCommandBuffer(cmd);
        cmd.Release();

        s_SeaShadowSun[idx] = sun;
        s_SeaShadowValid[idx] = true;
        return s_SeaShadow[idx];
    }
}
