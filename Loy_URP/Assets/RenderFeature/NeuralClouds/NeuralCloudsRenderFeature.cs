using UnityEngine;
using UnityEngine.Experimental.Rendering;
using UnityEngine.Rendering;
using UnityEngine.Rendering.RenderGraphModule;
using UnityEngine.Rendering.Universal;

/// <summary>
/// Standalone renderer feature that reproduces Kyle McDonald's Neural Clouds demo in URP.
/// A timeline controls the demo flight. Always Active also supports ordinary scene cameras.
/// </summary>
[DisallowMultipleRendererFeature("Neural Clouds")]
public class NeuralCloudsRenderFeature : ScriptableRendererFeature
{
    public Shader cloudShader;
    public Shader sunShader;
    public RenderPassEvent passEvent = RenderPassEvent.AfterRenderingSkybox;
    [Range(0.25f, 1f)] public float resolutionScale = 1f;
    [Tooltip("Render even without a NeuralCloudsTimeline in the scene, using the default daylight sun and the camera's own transform.")]
    public bool alwaysActive = false;
    [Tooltip("Render only the cloud layer and composite it over the existing scene/skybox instead of replacing the whole sky and sea.")]
    public bool cloudsOnly = false;
    [Tooltip("Cloud drift along world X and Z in units per second (Clouds Only without a timeline).")]
    public Vector2 windVelocity = new Vector2(20f, 6f);
    [Tooltip("Speed of rising 3D detail noise relative to the cloud body, in world units per second. Zero freezes the detail.")]
    [Range(0f, 40f)] public float rollingSpeed = 8f;
    [Tooltip("Local density variation inside the cloud volume.")]
    [Range(0f, 1f)] public float growthStrength = 0f;
    [Tooltip("Speed of the broad density noise in world units per second.")]
    [Range(0f, 80f)] public float growthSpeed = 24f;

    static readonly Vector3 DefaultSun = new Vector3(-0.72f, 0.57f, Mathf.Sqrt(1f - 0.72f * 0.72f - 0.57f * 0.57f));

    NeuralCloudsPass m_Pass;

    public override void Create()
    {
        NeuralCloudsResources.EnsureLoaded(sunShader);
        m_Pass = new NeuralCloudsPass(cloudShader, resolutionScale)
        {
            renderPassEvent = passEvent,
        };
    }

    public override void AddRenderPasses(ScriptableRenderer renderer, ref RenderingData renderingData)
    {
        if (m_Pass == null) return;
        bool timeline = NeuralCloudsState.active;
        if (!timeline && !alwaysActive) return;

        Camera cam = renderingData.cameraData.camera;
        if (cam == null) return;
        CameraType type = renderingData.cameraData.cameraType;
        if (type != CameraType.Game && type != CameraType.SceneView) return;

        if (!timeline)
            NeuralCloudsResources.EnsureSeaShadow(0, DefaultSun.normalized);
        renderingData.cameraData.requiresDepthTexture = true;

        m_Pass.resolutionScale = resolutionScale;
        m_Pass.renderPassEvent = passEvent;
        m_Pass.cloudsOnly = cloudsOnly;
        m_Pass.windVelocity = windVelocity;
        m_Pass.rollingSpeed = rollingSpeed;
        m_Pass.growthStrength = growthStrength;
        m_Pass.growthSpeed = growthSpeed;
        renderer.EnqueuePass(m_Pass);
    }

    protected override void Dispose(bool disposing)
    {
        m_Pass?.Dispose();
        m_Pass = null;
    }

    sealed class NeuralCloudsPass : ScriptableRenderPass
    {
        static readonly int IdField = Shader.PropertyToID("_NC_Field");
        static readonly int IdFine = Shader.PropertyToID("_NC_Fine");
        static readonly int IdProbes = Shader.PropertyToID("_NC_Probes");
        static readonly int IdShape = Shader.PropertyToID("_NC_Shape");
        static readonly int IdSunVolume = Shader.PropertyToID("_NC_SunVolume");
        static readonly int IdSunBlur = Shader.PropertyToID("_NC_SunBlur");
        static readonly int IdNoiseMap = Shader.PropertyToID("_NC_NoiseMap");
        static readonly int IdHistory = Shader.PropertyToID("_NC_History");
        static readonly int IdSeaShadow = Shader.PropertyToID("_NC_SeaShadow");
        static readonly int IdSource = Shader.PropertyToID("_NC_Source");
        static readonly int IdCamR = Shader.PropertyToID("_NC_CamR");
        static readonly int IdCamU = Shader.PropertyToID("_NC_CamU");
        static readonly int IdCamF = Shader.PropertyToID("_NC_CamF");
        static readonly int IdPrevR = Shader.PropertyToID("_NC_PrevR");
        static readonly int IdPrevU = Shader.PropertyToID("_NC_PrevU");
        static readonly int IdPrevF = Shader.PropertyToID("_NC_PrevF");
        static readonly int IdOrigin = Shader.PropertyToID("_NC_Origin");
        static readonly int IdPrevOrigin = Shader.PropertyToID("_NC_PrevOrigin");
        static readonly int IdSun = Shader.PropertyToID("_NC_Sun");
        static readonly int IdResolution = Shader.PropertyToID("_NC_Resolution");
        static readonly int IdOffset = Shader.PropertyToID("_NC_Offset");
        static readonly int IdDusk = Shader.PropertyToID("_NC_Dusk");
        static readonly int IdWarmth = Shader.PropertyToID("_NC_Warmth");
        static readonly int IdTime = Shader.PropertyToID("_NC_Time");
        static readonly int IdDetailOffset = Shader.PropertyToID("_NC_DetailOffset");
        static readonly int IdGrowth = Shader.PropertyToID("_NC_Growth");
        static readonly int IdStepScale = Shader.PropertyToID("_NC_StepScale");
        static readonly int IdJitter = Shader.PropertyToID("_NC_Jitter");
        static readonly int IdReuse = Shader.PropertyToID("_NC_Reuse");
        static readonly int IdSplit = Shader.PropertyToID("_NC_Split");
        static readonly int IdOldSplit = Shader.PropertyToID("_NC_OldSplit");
        static readonly int IdCustomSun = Shader.PropertyToID("_NC_CustomSun");
        static readonly int IdFocal = Shader.PropertyToID("_NC_Focal");
        static readonly int IdSceneColor = Shader.PropertyToID("_NC_SceneColor");
        static readonly int IdSceneDepth = Shader.PropertyToID("_NC_SceneDepth");
        static readonly int IdFarClip = Shader.PropertyToID("_NC_FarClip");
        static readonly int IdHasDepth = Shader.PropertyToID("_NC_HasDepth");
        static readonly int IdCloudsOnly = Shader.PropertyToID("_NC_CloudsOnly");
        static readonly int IdSceneLight = Shader.PropertyToID("_NC_SceneLight");
        static readonly int IdSceneSun = Shader.PropertyToID("_NC_SceneSun");
        static readonly int IdSceneSky = Shader.PropertyToID("_NC_SceneSky");

        readonly Material m_CloudMaterial;
        readonly ProfilingSampler m_Sampler = new ProfilingSampler("Neural Clouds");
        public float resolutionScale;
        public bool cloudsOnly;
        public Vector2 windVelocity;
        public float rollingSpeed;
        public float growthStrength, growthSpeed;
        Vector3 m_GrowthOffset;
        Vector3 m_DetailOffset;
        Vector2 m_WindOffset;
        double m_LastWindTime = double.NaN;

        RTHandle m_HistoryA, m_HistoryB;
        int m_HistoryW, m_HistoryH;
        int m_Frame;
        int m_LastResetToken = -1;
        bool m_Ping;
        Vector3 m_PrevOrigin, m_PrevR, m_PrevU, m_PrevF;
        float m_PrevSplit;

        static Color ToLinear(Color c)
        {
            return QualitySettings.activeColorSpace == ColorSpace.Linear ? c.linear : c;
        }

        public NeuralCloudsPass(Shader shader, float scale)
        {
            if (shader == null) shader = Shader.Find("Hidden/NeuralClouds/Cloud");
            if (shader != null)
            {
                m_CloudMaterial = new Material(shader) { hideFlags = HideFlags.HideAndDontSave };
            }
            resolutionScale = scale;
        }

        public void Dispose()
        {
            if (m_CloudMaterial != null) CoreUtils.Destroy(m_CloudMaterial);
            ReleaseHistory();
        }

        void ReleaseHistory()
        {
            if (m_HistoryA != null) { m_HistoryA.Release(); m_HistoryA = null; }
            if (m_HistoryB != null) { m_HistoryB.Release(); m_HistoryB = null; }
            m_HistoryW = m_HistoryH = 0;
        }

        void EnsureHistory(int w, int h)
        {
            if (m_HistoryA != null && m_HistoryB != null && m_HistoryW == w && m_HistoryH == h) return;
            ReleaseHistory();
            m_HistoryA = RTHandles.Alloc(w, h, 1, DepthBits.None, GraphicsFormat.R16G16B16A16_SFloat,
                FilterMode.Bilinear, TextureWrapMode.Clamp, TextureDimension.Tex2D, name: "_NeuralCloudsHistoryA");
            m_HistoryB = RTHandles.Alloc(w, h, 1, DepthBits.None, GraphicsFormat.R16G16B16A16_SFloat,
                FilterMode.Bilinear, TextureWrapMode.Clamp, TextureDimension.Tex2D, name: "_NeuralCloudsHistoryB");
            m_HistoryW = w;
            m_HistoryH = h;
            m_Frame = 0;
        }

        sealed class PassData
        {
            public Material material;
            public MaterialPropertyBlock block;
            public int passIndex;
            public int handleId;
            public TextureHandle handle;
            public int handle2Id;
            public TextureHandle handle2;
            public int handle3Id;
            public TextureHandle handle3;
        }

        public override void RecordRenderGraph(RenderGraph renderGraph, ContextContainer frameData)
        {
            if (m_CloudMaterial == null) return;
            bool timelineActive = NeuralCloudsState.active;
            double now = Time.timeAsDouble;
#if UNITY_EDITOR
            if (!Application.isPlaying) now = UnityEditor.EditorApplication.timeSinceStartup;
#endif
            if (cloudsOnly && !timelineActive && now > m_LastWindTime)
            {
                // The density and fine detail volumes repeat every 12288 world units.
                float dt = (float)(now - m_LastWindTime);
                m_GrowthOffset += new Vector3(-0.24f, 1f, 0.37f) * (growthSpeed * dt / 6144f);
                m_GrowthOffset.x %= 1f;
                m_GrowthOffset.y %= 1f;
                m_GrowthOffset.z %= 1f;
                m_WindOffset += windVelocity * dt;
                m_WindOffset.x %= 12288f;
                m_WindOffset.y %= 12288f;
                // Advance erosion in texture space independently of horizontal wind.
                m_DetailOffset += new Vector3(0.31f, 1f, -0.23f) * (rollingSpeed * dt * (20f / 12288f));
                m_DetailOffset.x %= 1f;
                m_DetailOffset.y %= 1f;
                m_DetailOffset.z %= 1f;
            }
            m_LastWindTime = now;

            UniversalResourceData resources = frameData.Get<UniversalResourceData>();
            if (resources.isActiveTargetBackBuffer) return;
            TextureHandle activeColor = resources.activeColorTexture;
            if (!activeColor.IsValid()) return;

            TextureDesc srcDesc = renderGraph.GetTextureDesc(activeColor);
            int fullW = Mathf.Max(1, srcDesc.width);
            int fullH = Mathf.Max(1, srcDesc.height);
            float scale = Mathf.Clamp(resolutionScale, 0.25f, 1f);
            int w = Mathf.Max(1, Mathf.RoundToInt(fullW * scale));
            int h = Mathf.Max(1, Mathf.RoundToInt(fullH * scale));

            NeuralCloudsResources.EnsureLoaded();
            EnsureHistory(w, h);

            if (m_LastResetToken != NeuralCloudsState.resetToken)
            {
                m_Frame = 0;
                m_LastResetToken = NeuralCloudsState.resetToken;
            }

            // Follow the camera that is actually rendering (Game view, Scene view orbit or a
            // script-driven transform). The timeline only supplies sun / time / dusk.
            Camera renderCamera = frameData.Get<UniversalCameraData>().camera;
            Vector3 origin;
            Vector3 camR;
            Vector3 camU;
            Vector3 camF;
            float focal;
            if (renderCamera != null)
            {
                Transform ct = renderCamera.transform;
                origin = ct.position;
                // Use cloud-relative coordinates for both ray marching and history reprojection.
                if (cloudsOnly)
                    origin -= new Vector3(m_WindOffset.x, 0f, m_WindOffset.y);
                camR = ct.right;
                camU = ct.up;
                focal = 0.5f / Mathf.Tan(Mathf.Max(1f, renderCamera.fieldOfView) * Mathf.Deg2Rad * 0.5f);
                camF = ct.forward * focal;
            }
            else
            {
                origin = NeuralCloudsState.origin;
                camR = NeuralCloudsState.camR;
                camU = NeuralCloudsState.camU;
                camF = NeuralCloudsState.camF;
                focal = NeuralCloudsState.focal;
            }
            // Fallback when no timeline exists in the scene: follow the scene's directional light and ambient.
            Vector3 sun;
            Vector4 sceneSun = Vector4.zero;
            Vector4 sceneSky = Vector4.zero;
            if (timelineActive)
            {
                sun = NeuralCloudsState.sun.normalized;
            }
            else
            {
                Light mainLight = RenderSettings.sun;
                if (mainLight == null)
                {
                    Light[] lights = Object.FindObjectsByType<Light>();
                    for (int i = 0; i < lights.Length; i++)
                    {
                        Light l = lights[i];
                        if (l.type == LightType.Directional && l.enabled && l.gameObject.activeInHierarchy)
                        {
                            mainLight = l;
                            break;
                        }
                    }
                }
                if (mainLight != null && mainLight.type == LightType.Directional && mainLight.enabled)
                {
                    sun = (-mainLight.transform.forward).normalized;
                    Color lc = mainLight.color;
                    float li = Mathf.Max(0f, mainLight.intensity);
                    sceneSun = new Vector4(lc.r * li, lc.g * li, lc.b * li, 0f);
                }
                else
                {
                    sun = new Vector3(-0.72f, 0.57f, Mathf.Sqrt(1f - 0.72f * 0.72f - 0.57f * 0.57f)).normalized;
                }
                // Sky ambient: prefer the stylized skybox material's own colours (they follow time of day),
                // otherwise fall back to Unity's ambient probe / ambient color.
                Vector3 skyLinear = Vector3.zero;
                bool gotSky = false;
                Material sky = RenderSettings.skybox;
                if (sky != null && sky.HasProperty("_ZenithColor") && sky.HasProperty("_HorizonColor") && sky.HasProperty("_GroundColor"))
                {
                    Color z = ToLinear(sky.GetColor("_ZenithColor"));
                    Color horizon = ToLinear(sky.GetColor("_HorizonColor"));
                    Color g = ToLinear(sky.GetColor("_GroundColor"));
                    skyLinear = (new Vector3(z.r, z.g, z.b) * 0.4f
                        + new Vector3(horizon.r, horizon.g, horizon.b) * 0.4f
                        + new Vector3(g.r, g.g, g.b) * 0.2f) * Mathf.Max(0f, RenderSettings.ambientIntensity);
                    gotSky = true;
                }
                if (!gotSky)
                {
                    Color amb = RenderSettings.ambientLight;
                    if (amb.maxColorComponent < 0.0005f && RenderSettings.ambientMode != AmbientMode.Flat)
                    {
                        SphericalHarmonicsL2 probe = RenderSettings.ambientProbe;
                        Color[] res = new Color[1];
                        probe.Evaluate(new[] { Vector3.up }, res);
                        amb = res[0];
                    }
                    Color al = ToLinear(amb);
                    skyLinear = new Vector3(al.r, al.g, al.b) * Mathf.Max(0f, RenderSettings.ambientIntensity);
                }
                sceneSky = new Vector4(Mathf.Max(0f, skyLinear.x), Mathf.Max(0f, skyLinear.y), Mathf.Max(0f, skyLinear.z), 0f);
            }
            int probesIndex = timelineActive ? NeuralCloudsState.probesIndex : 0;
            float dusk = timelineActive ? NeuralCloudsState.dusk : 0f;
            float warmth = timelineActive ? NeuralCloudsState.warmth : 0f;
            float timeValue = timelineActive ? NeuralCloudsState.time : 0f;
            float stepScale = timelineActive ? NeuralCloudsState.stepScale : 0.53f;
            bool still = timelineActive && NeuralCloudsState.still;
            bool customSun = timelineActive && NeuralCloudsState.customSun;
            float split = timelineActive ? NeuralCloudsState.split : 0f;

            if (m_Frame == 0)
            {
                m_PrevOrigin = origin;
                m_PrevR = camR;
                m_PrevU = camU;
                m_PrevF = camF;
                m_PrevSplit = split;
            }

            float jitter = Mathf.Repeat(m_Frame * 0.61803398875f, 1f);
            Vector2 offset = new Vector2(
                Mathf.Repeat((m_Frame + 0.5f) * 0.754877666f, 1f) - 0.5f,
                Mathf.Repeat((m_Frame + 0.5f) * 0.569840296f, 1f) - 0.5f);
            float reuse = Mathf.Min(m_Frame / (m_Frame + 1f), still ? 0.96f : 0.76f);

            Texture3D probes = NeuralCloudsResources.Probes(probesIndex);
            RenderTexture seaShadow = NeuralCloudsResources.EnsureSeaShadow(probesIndex, sun);

            RTHandle histRead = m_Ping ? m_HistoryB : m_HistoryA;
            RTHandle histWrite = m_Ping ? m_HistoryA : m_HistoryB;
            TextureHandle histReadHandle = renderGraph.ImportTexture(histRead);
            TextureHandle histWriteHandle = renderGraph.ImportTexture(histWrite);

            MaterialPropertyBlock cloudBlock = new MaterialPropertyBlock();
            cloudBlock.SetTexture(IdField, NeuralCloudsResources.Field);
            cloudBlock.SetTexture(IdFine, NeuralCloudsResources.Fine);
            cloudBlock.SetTexture(IdProbes, probes);
            cloudBlock.SetTexture(IdShape, NeuralCloudsResources.Shape);
            cloudBlock.SetTexture(IdSunVolume, probes);
            cloudBlock.SetTexture(IdSunBlur, probes);
            cloudBlock.SetTexture(IdNoiseMap, NeuralCloudsResources.NoiseMap);
            if (seaShadow != null) cloudBlock.SetTexture(IdSeaShadow, seaShadow);
            cloudBlock.SetVector(IdCamR, camR);
            cloudBlock.SetVector(IdCamU, camU);
            cloudBlock.SetVector(IdCamF, camF);
            cloudBlock.SetVector(IdPrevR, m_PrevR);
            cloudBlock.SetVector(IdPrevU, m_PrevU);
            cloudBlock.SetVector(IdPrevF, m_PrevF);
            cloudBlock.SetVector(IdOrigin, origin);
            cloudBlock.SetVector(IdPrevOrigin, m_PrevOrigin);
            cloudBlock.SetVector(IdSun, sun);
            cloudBlock.SetVector(IdResolution, new Vector4(w, h, 1f / w, 1f / h));
            cloudBlock.SetVector(IdOffset, offset);
            cloudBlock.SetFloat(IdDusk, dusk);
            cloudBlock.SetFloat(IdWarmth, warmth);
            cloudBlock.SetFloat(IdTime, timeValue);
            cloudBlock.SetVector(IdDetailOffset, cloudsOnly && !timelineActive ? m_DetailOffset : Vector3.zero);
            cloudBlock.SetVector(IdGrowth, new Vector4(m_GrowthOffset.x, m_GrowthOffset.y, m_GrowthOffset.z,
                cloudsOnly && !timelineActive ? growthStrength : 0f));
            cloudBlock.SetFloat(IdStepScale, stepScale);
            cloudBlock.SetFloat(IdJitter, jitter);
            cloudBlock.SetFloat(IdReuse, reuse);
            cloudBlock.SetFloat(IdSplit, split);
            cloudBlock.SetFloat(IdOldSplit, m_PrevSplit);
            cloudBlock.SetFloat(IdCustomSun, customSun ? 1f : 0f);
            cloudBlock.SetFloat(IdFocal, focal);
            cloudBlock.SetFloat(IdCloudsOnly, cloudsOnly ? 1f : 0f);
            cloudBlock.SetFloat(IdSceneLight, timelineActive ? 0f : 1f);
            cloudBlock.SetVector(IdSceneSun, sceneSun);
            cloudBlock.SetVector(IdSceneSky, sceneSky);

            renderGraph.BeginProfilingSampler(m_Sampler);

            using (var builder = renderGraph.AddRasterRenderPass<PassData>("Neural Clouds", out PassData data, m_Sampler))
            {
                data.material = m_CloudMaterial;
                data.block = cloudBlock;
                data.passIndex = 0;
                data.handleId = IdHistory;
                data.handle = histReadHandle;

                builder.UseTexture(histReadHandle, AccessFlags.Read);
                builder.SetRenderAttachment(histWriteHandle, 0, AccessFlags.Write);
                builder.SetRenderFunc(static (PassData passData, RasterGraphContext ctx) =>
                {
                    passData.block.SetTexture(passData.handleId, passData.handle);
                    ctx.cmd.DrawProcedural(Matrix4x4.identity, passData.material, passData.passIndex,
                        MeshTopology.Triangles, 3, 1, passData.block);
                });
            }

            TextureDesc outDesc = srcDesc;
            outDesc.width = fullW;
            outDesc.height = fullH;
            outDesc.depthBufferBits = 0;
            outDesc.msaaSamples = MSAASamples.None;
            outDesc.clearBuffer = false;
            outDesc.format = GraphicsFormat.R16G16B16A16_SFloat;
            outDesc.name = "_NeuralCloudsFinal";
            TextureHandle finalColor = renderGraph.CreateTexture(outDesc);

            // Only replace sky pixels; scene geometry is kept from the current camera color.
            TextureHandle sceneDepth = resources.cameraDepthTexture;
            bool hasDepth = sceneDepth.IsValid();

            MaterialPropertyBlock finishBlock = new MaterialPropertyBlock();
            finishBlock.SetVector(IdResolution, new Vector4(w, h, 1f / w, 1f / h));
            finishBlock.SetFloat(IdFarClip, renderCamera != null ? renderCamera.farClipPlane : 60000f);
            finishBlock.SetFloat(IdHasDepth, hasDepth ? 1f : 0f);
            finishBlock.SetFloat(IdCloudsOnly, cloudsOnly ? 1f : 0f);

            using (var builder = renderGraph.AddRasterRenderPass<PassData>("Neural Clouds Finish", out PassData data, m_Sampler))
            {
                data.material = m_CloudMaterial;
                data.block = finishBlock;
                data.passIndex = 1;
                data.handleId = IdSource;
                data.handle = histWriteHandle;
                data.handle2Id = IdSceneColor;
                data.handle2 = activeColor;
                data.handle3Id = IdSceneDepth;
                data.handle3 = sceneDepth;

                builder.UseTexture(histWriteHandle, AccessFlags.Read);
                builder.UseTexture(activeColor, AccessFlags.Read);
                if (hasDepth) builder.UseTexture(sceneDepth, AccessFlags.Read);
                builder.SetRenderAttachment(finalColor, 0, AccessFlags.Write);
                builder.SetRenderFunc(static (PassData passData, RasterGraphContext ctx) =>
                {
                    passData.block.SetTexture(passData.handleId, passData.handle);
                    passData.block.SetTexture(passData.handle2Id, passData.handle2);
                    if (passData.handle3.IsValid())
                        passData.block.SetTexture(passData.handle3Id, passData.handle3);
                    ctx.cmd.DrawProcedural(Matrix4x4.identity, passData.material, passData.passIndex,
                        MeshTopology.Triangles, 3, 1, passData.block);
                });
            }

            renderGraph.EndProfilingSampler(m_Sampler);

            resources.cameraColor = finalColor;

            m_Ping = !m_Ping;
            m_Frame++;
            m_PrevOrigin = origin;
            m_PrevR = camR;
            m_PrevU = camU;
            m_PrevF = camF;
            m_PrevSplit = split;
        }
    }
}
