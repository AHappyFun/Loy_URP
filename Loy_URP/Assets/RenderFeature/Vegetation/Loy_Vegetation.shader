Shader "Loy/VegetationGrass"
{
    Properties
    {
        _BaseMap ("Base Map", 2D) = "white" {}
        _TintMin ("Tint Min", Color) = (1,1,1,1)
        _TintMax ("Tint Max", Color) = (1,1,1,1)
        _WindStrength ("Wind Strength", Float) = 1
        _WindSpeed ("Wind Speed", Float) = 1
        _WindDirection ("Wind Direction (XZ)", Vector) = (1, 0, 0, 0)
        _WindFrequency ("Wind Frequency", Float) = 0.15
        _Smoothness ("Smoothness", Range(0,1)) = 0.1
        _Translucency ("Translucency", Range(0,1)) = 0.6
        _SheenStrength ("Sheen Strength", Range(0,1)) = 0.5
        _SheenPower ("Sheen Power", Range(1,16)) = 4
        _GlobalScale ("Global Scale", Float) = 1
        _AmbientStrength ("Ambient Strength", Range(0,5)) = 1.5
        _Cutoff ("Alpha Cutoff", Range(0,1)) = 0.4
        _PlantHeight ("Plant height (0 = legacy cards)", Float) = 0
    }

    SubShader
    {
        Tags { "RenderType" = "Opaque" "RenderPipeline" = "UniversalPipeline" "Queue" = "AlphaTest" }

        HLSLINCLUDE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

        struct VegetationVisible
        {
            float4 positionScale;
            float4 rotSeedPad;
        };

        StructuredBuffer<VegetationVisible> _Visible;

        // The indirect draw happens after the GI depth prepass. Use the ground
        // at the instance root, not the sky or facade behind a leaf.
        #if defined(_SCREEN_SPACE_IRRADIANCE)
        half3 PlantIrradiance(float4 rootCS, half3 normalWS)
        {
            float2 uv = rootCS.xy / max(rootCS.w, 1e-5);
            if (rootCS.w <= 0 || any(uv < 0) || any(uv >= 1))
                return SampleSH(normalWS);
            return SampleScreenSpaceGI(uint2(uv * _ScaledScreenParams.xy), GetInvPreExposureMultiplier());
        }
        #endif

        TEXTURE2D(_BaseMap);
        SAMPLER(sampler_BaseMap);

        float4 _TintMin;
        float4 _TintMax;
        float _WindStrength;
        float _WindSpeed;
        float4 _WindDirection;
        float _WindFrequency;
        float _Smoothness;
        float _Translucency;
        float _SheenStrength;
        float _SheenPower;
        float _GlobalScale;
        float _AmbientStrength;
        float _Cutoff;
        float _PlantHeight;

        // 场景控制脚本（GrassRuntimeControl）设置的全局覆盖值。
        // >0 时用它替代 _AmbientStrength，保证 Inspector 修改能实时生效
        //（shader 全局变量不经过 MPB/材质，一定能传到 shader）。
        float _GrassAmbientOverride;

        struct Attributes
        {
            float3 positionOS : POSITION;
            float3 normalOS : NORMAL;
            float2 uv : TEXCOORD0;
            uint instanceID : SV_InstanceID;
        };

        float Hash01(uint seed)
        {
            seed = (seed ^ 61u) ^ (seed >> 16u);
            seed *= 9u;
            seed = seed ^ (seed >> 4u);
            seed *= 0x27d4eb2du;
            seed = seed ^ (seed >> 15u);
            return frac(seed * (1.0 / 4294967296.0));
        }

        float3 RotateY(float3 v, float angle)
        {
            float s = sin(angle);
            float c = cos(angle);
            return float3(v.x * c + v.z * s, v.y, -v.x * s + v.z * c);
        }

        // Shared per-vertex work: reads the instance's visible-buffer slot, applies
        // rotation/scale/wind displacement, and returns world position + tint.
        void ComputeVegetationVertex(Attributes IN, out float3 worldPos, out float3 normalWS, out half3 tint)
        {
            VegetationVisible v = _Visible[IN.instanceID];
            worldPos = v.positionScale.xyz;
            float scale = v.positionScale.w * _GlobalScale;
            float rotY = v.rotSeedPad.x;
            uint seed = asuint(v.rotSeedPad.y);

            float3 local = RotateY(IN.positionOS, rotY) * scale;
            worldPos += local;

            float2 windDir = normalize(_WindDirection.xz + float2(1e-5, 0));
            float flow = dot(worldPos.xz, windDir) * _WindFrequency; // 沿风向的空间坐标
            float tWind = _Time.y * _WindSpeed;                      // 时间

            // 多层正弦叠加：不同频率/相位合成类噪声的复合波形
            float wave = sin(flow + tWind);
            wave += 0.7 * sin(flow * 1.9 + tWind * 1.5 + 2.1);
            wave += 0.4 * sin(flow * 3.7 + tWind * 2.3 + 4.5);
            wave *= 0.5; // 归一化到约 [-1, 1]

            // 低频阵风包络：风"一阵强一阵弱"，产生一波一波的传播感
            float gust = 0.5 + 0.5 * sin(flow * 0.25 - tWind * 0.4 + 1.3);

            // 每株草的个体差异（小相位偏移，保留差异但不破坏整体波场）
            float perInstanceOffset = (Hash01(seed) - 0.5) * 0.25;

            float wind = (wave * lerp(0.3, 1.0, gust) + perInstanceOffset) * _WindStrength;
            // Atlas UVs are unrelated to the leaf's height above its root.
            float height = saturate(IN.positionOS.y / max(_PlantHeight, 0.001));
            float bend = _PlantHeight > 0 ? height * height * scale : IN.uv.y;
            worldPos.xz += windDir * wind * bend * 0.15;

            // 草地统一用朝上法线（billboard normal）。十字片是双面渲染(Cull Off)，
            // 若用法线水平朝外的真实法线，背光叶片的 ndotl=0 会让整片纯黑，
            // 且 SampleSH 采样环境光的方向也不对，导致调 Environment Lighting 没反应。
            // 朝上法线让方向光 + 环境光对每片草都稳定、均匀地响应。
            normalWS = float3(0.0, 1.0, 0.0);

            float tColor = Hash01(seed + 1u);   // 主色调
            float tLuma = Hash01(seed + 3u);    // 明暗斑驳
            tint = lerp(_TintMin.rgb, _TintMax.rgb, tColor) * lerp(0.75, 1.25, tLuma);
            if (_PlantHeight > 0)
            {
                float3 leaf = RotateY(IN.normalOS, rotY);
                leaf.y = abs(leaf.y);
                normalWS = normalize(leaf + float3(0, 0.68, 0));
                float patchTone = sin(dot(v.positionScale.xz, float2(.83, .51))) *
                                  sin(dot(v.positionScale.xz, float2(-.37, 1.27)));
                tint *= lerp(.36, 1.08, smoothstep(0, .72, height)) *
                        lerp(1.0.xxx, float3(1.2, 1.02, .8), saturate(patchTone));
            }
        }

        // 草叶 albedo：垂直渐变（根部暗、梢部偏黄亮），更接近真实草叶
        half3 VegetationAlbedo(half3 tint, float uvY)
        {
            if (_PlantHeight > 0) return tint;
            half3 root = tint * 0.7;
            half3 tip = tint * half3(1.08, 1.02, 0.8) * 1.15;
            return lerp(root, tip, uvY);
        }
        ENDHLSL

        // ---------------------------------------------------------------------
        // Forward (used by compatibility-mode renderers / forward-only fallback)
        // ---------------------------------------------------------------------
        Pass
        {
            Name "ForwardLit"
            Tags { "LightMode" = "UniversalForward" }
            Cull Off
            ZWrite On
            ZTest LEqual

            HLSLPROGRAM
            #pragma target 4.5
            #pragma multi_compile _ _SCREEN_SPACE_IRRADIANCE
            #pragma vertex vert
            #pragma fragment frag
            #include_with_pragmas "Packages/com.unity.render-pipelines.universal/ShaderLibrary/ProbeVolumeVariants.hlsl"

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float3 normalWS : TEXCOORD0;
                float2 uv : TEXCOORD1;
                half3 tint : TEXCOORD2;
                float3 positionWS : TEXCOORD3;
                half3 vertexSH : TEXCOORD4;
                #if defined(_SCREEN_SPACE_IRRADIANCE)
                    nointerpolation float4 rootCS : TEXCOORD6;
                #endif
                #ifdef USE_APV_PROBE_OCCLUSION
                    float4 probeOcclusion : TEXCOORD5;
                #endif
            };

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                float3 worldPos, normalWS;
                half3 tint;
                ComputeVegetationVertex(IN, worldPos, normalWS, tint);

                OUT.positionCS = TransformWorldToHClip(worldPos);
                OUT.normalWS = normalWS;
                OUT.uv = IN.uv;
                OUT.tint = tint;
                OUT.positionWS = worldPos;
                #if defined(_SCREEN_SPACE_IRRADIANCE)
                    OUT.rootCS = ComputeScreenPos(TransformWorldToHClip(_Visible[IN.instanceID].positionScale.xyz));
                #endif
                OUTPUT_SH4(worldPos, normalWS, GetWorldSpaceNormalizeViewDir(worldPos), OUT.vertexSH, OUT.probeOcclusion);
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                half4 tex = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv);
                clip(tex.a - _Cutoff);

                Light mainLight = GetMainLight();
                float3 normalWS = normalize(IN.normalWS);
                half ndotl = saturate(dot(normalWS, mainLight.direction)) * 0.5 + 0.5;

                half3 albedo = VegetationAlbedo(tex.rgb * IN.tint, IN.uv.y);
                half4 probeOcclusion = half4(0, 0, 0, 0);
                #if defined(_SCREEN_SPACE_IRRADIANCE)
                    half3 bakedGI = PlantIrradiance(IN.rootCS, normalWS);
                #elif defined(PROBE_VOLUMES_L1) || defined(PROBE_VOLUMES_L2)
                    half3 bakedGI = SAMPLE_GI(IN.vertexSH,
                        GetAbsolutePositionWS(IN.positionWS), normalWS,
                        GetWorldSpaceNormalizeViewDir(IN.positionWS), IN.positionCS.xy,
                        IN.probeOcclusion, probeOcclusion);
                #else
                    half3 bakedGI = SampleSHPixel(IN.vertexSH, normalWS);
                #endif
                float ambientMul = _GrassAmbientOverride > 0.0 ? _GrassAmbientOverride : _AmbientStrength;
                half3 color = albedo * (mainLight.color * ndotl + bakedGI * ambientMul);
                return half4(color, 1);
            }
            ENDHLSL
        }

        // ---------------------------------------------------------------------
        // GBuffer (Deferred renderer). Lets grass participate in deferred
        // lighting: shadows and additional lights are resolved later by the
        // renderer's deferred lighting pass, same as every other opaque.
        // ---------------------------------------------------------------------
        Pass
        {
            Name "GBuffer"
            Tags { "LightMode" = "UniversalGBuffer" }
            Cull Off
            ZWrite On
            ZTest LEqual

            HLSLPROGRAM
            #pragma target 4.5
            #pragma exclude_renderers gles3 glcore
            #pragma multi_compile _ _SCREEN_SPACE_IRRADIANCE
            #pragma vertex vert
            #pragma fragment frag

            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
            #pragma multi_compile _ LIGHTMAP_SHADOW_MIXING
            #pragma multi_compile _ SHADOWS_SHADOWMASK
            #include_with_pragmas "Packages/com.unity.render-pipelines.universal/ShaderLibrary/ProbeVolumeVariants.hlsl"
            #pragma multi_compile_fragment _ _SHADOWS_SOFT _SHADOWS_SOFT_LOW _SHADOWS_SOFT_MEDIUM _SHADOWS_SOFT_HIGH
            #pragma multi_compile_fragment _ _GBUFFER_NORMALS_OCT
            #pragma multi_compile_fragment _ _RENDER_PASS_ENABLED
            #pragma multi_compile_fragment _ LOY_RENDER_DEBUG

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/GBufferOutput.hlsl"
            #include "Assets/GameRes/Shader/LoyRenderDebug.hlsl"

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float3 normalWS : TEXCOORD0;
                float2 uv : TEXCOORD1;
                half3 tint : TEXCOORD2;
                float3 positionWS : TEXCOORD3;
                float4 shadowCoord : TEXCOORD4;
                half3 vertexSH : TEXCOORD5;
                #if defined(_SCREEN_SPACE_IRRADIANCE)
                    nointerpolation float4 rootCS : TEXCOORD7;
                #endif
                #ifdef USE_APV_PROBE_OCCLUSION
                    float4 probeOcclusion : TEXCOORD6;
                #endif
            };

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                float3 worldPos, normalWS;
                half3 tint;
                ComputeVegetationVertex(IN, worldPos, normalWS, tint);

                OUT.positionCS = TransformWorldToHClip(worldPos);
                OUT.normalWS = normalWS;
                OUT.uv = IN.uv;
                OUT.tint = tint;
                OUT.positionWS = worldPos;
                OUT.shadowCoord = TransformWorldToShadowCoord(worldPos);
                #if defined(_SCREEN_SPACE_IRRADIANCE)
                    OUT.rootCS = ComputeScreenPos(TransformWorldToHClip(_Visible[IN.instanceID].positionScale.xyz));
                #endif
                OUTPUT_SH4(worldPos, normalWS, GetWorldSpaceNormalizeViewDir(worldPos), OUT.vertexSH, OUT.probeOcclusion);
                return OUT;
            }

            GBufferFragOutput frag(Varyings IN)
            {
                half4 tex = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, IN.uv);
                clip(tex.a - _Cutoff);

                InputData inputData = (InputData)0;
                inputData.positionWS = IN.positionWS;
                inputData.positionCS = IN.positionCS;
                inputData.normalWS = normalize(IN.normalWS);
                inputData.viewDirectionWS = GetWorldSpaceNormalizeViewDir(IN.positionWS);
                inputData.shadowCoord = IN.shadowCoord;
                inputData.fogCoord = 0;
                inputData.vertexLighting = half3(0, 0, 0);
                // 环境光 = SH（方向性）+ _GlossyEnvironmentColor 兜底（URP 全局，保证非零）
                // 乘数优先用 _GrassAmbientOverride（场景脚本实时设置），否则用材质/MPB 的 _AmbientStrength
                inputData.shadowMask = half4(0, 0, 0, 0);
                #if defined(_SCREEN_SPACE_IRRADIANCE)
                    half3 ambientGI = PlantIrradiance(IN.rootCS, inputData.normalWS);
                    inputData.shadowMask = 1.0h;
                #elif defined(PROBE_VOLUMES_L1) || defined(PROBE_VOLUMES_L2)
                    half3 ambientGI = SAMPLE_GI(IN.vertexSH,
                        GetAbsolutePositionWS(inputData.positionWS),
                        inputData.normalWS,
                        inputData.viewDirectionWS,
                        inputData.positionCS.xy,
                        IN.probeOcclusion,
                        inputData.shadowMask);
                #else
                    half3 ambientGI = max(SampleSHPixel(IN.vertexSH, inputData.normalWS), _GlossyEnvironmentColor.rgb);
                    inputData.shadowMask = half4(1, 1, 1, 1);
                #endif
                float ambientMul = _GrassAmbientOverride > 0.0 ? _GrassAmbientOverride : _AmbientStrength;
                inputData.bakedGI = ambientGI * ambientMul;
                inputData.normalizedScreenSpaceUV = GetNormalizedScreenSpaceUV(IN.positionCS);

                // albedo = 纹理 RGB × 逐株 tint（写实：草叶颜色来自贴图，tint 做逐株变化）
                half3 albedo = VegetationAlbedo(tex.rgb * IN.tint, IN.uv.y);
                half occlusion = 1.0h;
                half alpha = 1.0h;

                // 草地用半 Lambert 提升 diffuse 权重（草叶多散射，高光不该被 diffuse 压制）。
                // 反射率走 0.04 介电常数，配合 GrassDeferred 里的 sheen 高光项。
                half reflectivity = 0.04h;
                BRDFData brdfData;
                InitializeBRDFDataDirect(albedo,
                    albedo * (1.0h - reflectivity),          // diffuse
                    half3(reflectivity, reflectivity, reflectivity), // specular（介电）
                    reflectivity,
                    1.0h - reflectivity,
                    _Smoothness, alpha, brdfData);

                Light mainLight = GetMainLight(inputData.shadowCoord, inputData.positionWS, inputData.shadowMask);
                MixRealtimeAndBakedGI(mainLight, inputData.normalWS, inputData.bakedGI, inputData.shadowMask);
                half3 color = GlobalIllumination(brdfData, (BRDFData)0, 0, inputData.bakedGI, occlusion,
                                                  inputData.positionWS, inputData.normalWS, inputData.viewDirectionWS,
                                                  inputData.normalizedScreenSpaceUV);

                GBufferFragOutput output = PackGBuffersBRDFData(brdfData, inputData, _Smoothness, color, occlusion);

                #if defined(LOY_RENDER_DEBUG)
                    output.color.rgb = LoyGetSurfaceDebugColor(albedo, 0.0h.xxx, color,
                        inputData.normalWS, _Smoothness, 0.0h, occlusion);
                #endif

                // 打上草地 shading model 标记，延迟光照阶段走 GrassDeferredLighting
                uint flags = UnpackGBufferMaterialFlags(output.gBuffer0.a) | kMaterialFlagGrass;
                output.gBuffer0.a = PackGBufferMaterialFlags(flags);

                // 草地参数写入 customData（延迟光照阶段读取）：
                //   R = 透光强度 translucency
                //   G = sheen 高光强度
                //   B = sheen 高光宽度（power / 16，因为 customData 是 UNorm 0~1）
                //   A = ambient 强度（/ 5 归一化；延迟阶段实际不用，环境光已在上面 bakedGI 生效）
                output.customData = half4(_Translucency, _SheenStrength, _SheenPower * (1.0h / 16.0h), _AmbientStrength * 0.2h);

                return output;
            }
            ENDHLSL
        }
    }
}
