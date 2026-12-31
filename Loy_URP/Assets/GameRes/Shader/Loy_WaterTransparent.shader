Shader "Loy/WaterTransparent"
{
    Properties
    {
        [MainTexture] _BaseMap("Base Map", 2D) = "white" {}
        [MainColor] _BaseColor("Water Tint / Opacity", Color) = (1, 1, 1, 1)
        _Smoothness("Smoothness", Range(0,1)) = 0.9
        [Normal] _BumpMap("Normal Map (optional detail)", 2D) = "bump" {}
        _BumpScale("Normal Strength", Range(0,2)) = 0.5

        [Header(Refraction and Reflection)]
        _RefractionStrength("Refraction Strength", Range(0, 0.5)) = 0.06
        _ReflectionStrength("Reflection Strength", Range(0, 2)) = 1
        _FresnelPower("Fresnel Power", Range(1, 8)) = 5
        _FresnelMin("Fresnel Min", Range(0, 1)) = 0.02

        [Header(Depth Color)]
        _ShallowColor("Shallow Color", Color) = (0.20, 0.55, 0.80, 1)
        _DeepColor("Deep Color", Color) = (0.005, 0.13, 0.32, 1)
        _DepthDistance("Depth Distance", Range(0.1, 30)) = 2.5
        _Absorption("Absorption", Range(0, 8)) = 0.9

        [Header(Waves)]
        _WaveScale("Wave Scale", Range(0.1, 30)) = 5
        _WaveAmplitude("Wave Amplitude", Range(0, 2)) = 0.25
        _WaveSpeed("Wave Speed", Range(0, 8)) = 1.2
        _WaveHeightScale("Wave Height Scale (Vertex)", Range(0, 2)) = 1.0
        [Space]
        _ShoreFadeDistance("Shore Fade Distance", Range(0, 5)) = 1.2

        [Header(Foam)]
        [Toggle(_LAKE_FOAM)] _LakeFoam("Baked Shore Foam", Float) = 0
        [NoScaleOffset] _ShoreMap("Waterline Distance", 2D) = "white" {}
        [NoScaleOffset] _FoamPattern("Foam Pattern", 2D) = "white" {}
        _ShoreRect("World XZ Origin and Inverse Size", Vector) = (0,0,1,1)
        _FoamSpeed("Foam Speed", Range(0, 3)) = 1
        _FoamBreakup("Near Foam Breakup", Range(0, 1)) = 0.85
        _FoamColor("Foam Color", Color) = (0.9, 0.95, 1, 1)
        _FoamDistance("Foam Distance", Range(0.01, 3)) = 0.35
        _FoamNoiseScale("Foam Noise Scale", Range(0, 60)) = 14
        _FoamNoiseStrength("Foam Noise Strength", Range(0, 1)) = 0.3

        [Header(Lighting)]
        _SpecularStrength("Specular Strength", Range(0, 6)) = 2

        [HideInInspector] _Cull("__cull", Float) = 2.0
        [HideInInspector] _ZWrite("__zw", Float) = 0.0
    }

    SubShader
    {
        Tags
        {
            "RenderPipeline" = "UniversalPipeline"
            "RenderType" = "Transparent"
            "Queue" = "Transparent"
            "IgnoreProjector" = "True"
        }

        HLSLINCLUDE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

        // 所有材质属性必须放在 UnityPerMaterial 中，SRP Batcher 才能生效。
        // 注意：CBUFFER 内不能使用 ifdef 改变布局，否则 SRP Batcher 无法工作。
        CBUFFER_START(UnityPerMaterial)
            float4 _BaseMap_ST;
            half4 _BaseColor;
            half4 _ShallowColor;
            half4 _DeepColor;
            half4 _FoamColor;
            float4 _ShoreRect;
            half _FoamSpeed;
            half _FoamBreakup;
            half _Smoothness;
            half _BumpScale;
            half _RefractionStrength;
            half _ReflectionStrength;
            half _FresnelPower;
            half _FresnelMin;
            half _DepthDistance;
            half _Absorption;
            half _WaveScale;
            half _WaveAmplitude;
            half _WaveSpeed;
            half _WaveHeightScale;
            half _ShoreFadeDistance;
            half _FoamDistance;
            half _FoamNoiseScale;
            half _FoamNoiseStrength;
            half _SpecularStrength;
        CBUFFER_END

        TEXTURE2D(_BaseMap); SAMPLER(sampler_BaseMap);
        ENDHLSL

        Pass
        {
            Name "Forward"
            Tags { "LightMode" = "LoyWaterSurface" }

            Blend SrcAlpha OneMinusSrcAlpha
            ZWrite [_ZWrite]
            ZTest LEqual
            Cull [_Cull]

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex WaterVert
            #pragma fragment WaterFrag
            #pragma multi_compile_fog
            #pragma shader_feature_local_fragment _LAKE_FOAM
            #pragma multi_compile_fragment _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
            #pragma multi_compile_fragment _ _SHADOWS_SOFT
            #pragma multi_compile_fragment _ LOY_RENDER_DEBUG

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareOpaqueTexture.hlsl"
            #include "LoyRenderDebug.hlsl"

            TEXTURE2D(_BumpMap); SAMPLER(sampler_BumpMap);
            TEXTURE2D(_ShoreMap); SAMPLER(sampler_ShoreMap);
            TEXTURE2D(_FoamPattern); SAMPLER(sampler_FoamPattern);
            TEXTURE2D(_WaterReflectionTex); SAMPLER(sampler_WaterReflectionTex);

            struct Attributes
            {
                float4 positionOS : POSITION;
                float3 normalOS : NORMAL;
                float4 tangentOS : TANGENT;
                float2 uv : TEXCOORD0;
                float2 uv1 : TEXCOORD1;   // x = 到岸距离（米），供岸线波浪减幅
                UNITY_VERTEX_INPUT_INSTANCE_ID
            };

            struct Varyings
            {
                float4 positionCS : SV_POSITION;
                float3 positionWS : TEXCOORD0;
                half3 normalWS : TEXCOORD1;
                half3 tangentWS : TEXCOORD2;
                half3 bitangentWS : TEXCOORD3;
                float2 uv : TEXCOORD4;
                half fogFactor : TEXCOORD5;
                float2 uv1 : TEXCOORD6;
                UNITY_VERTEX_INPUT_INSTANCE_ID
                UNITY_VERTEX_OUTPUT_STEREO
            };

            // 程序化水面高度场：一组方向/频率不同的正弦波叠加。
            // 同时供顶点位移（h）和片段法线（dhdx/dhdz）使用，保证几何位移与光照法线一致。
            struct WaterWaveData
            {
                half h;      // 高度（p 空间，未乘 _WaveAmplitude/_WaveHeightScale）
                half dhdx;   // 高度对 x 偏导（p 空间）
                half dhdz;   // 高度对 z 偏导（p 空间）
            };

            WaterWaveData WaterWave(float2 p, half t)
            {
                WaterWaveData w = (WaterWaveData)0;
                // 主波（沿 X 传播）
                float w1 = p.x * 1.0 + t * 1.0;
                w.h    += 0.55 * sin(w1);
                w.dhdx += 0.55 * cos(w1);
                // 次波（沿 Z 传播，反向）
                float w2 = p.y * 1.0 - t * 1.3;
                w.h    += 0.30 * sin(w2);
                w.dhdz += 0.30 * cos(w2);
                // 斜向波
                float w3 = 0.7 * p.x + 0.7 * p.y + t * 0.7;
                w.h    += 0.22 * sin(w3);
                w.dhdx += 0.22 * 0.7 * cos(w3);
                w.dhdz += 0.22 * 0.7 * cos(w3);
                // 交叉细波
                float w4 = 1.6 * p.x - 0.8 * p.y + t * 0.5;
                w.h    += 0.12 * sin(w4);
                w.dhdx += 0.12 * 1.6 * cos(w4);
                float w5 = -0.8 * p.x + 1.6 * p.y - t * 0.5;
                w.h    += 0.12 * sin(w5);
                w.dhdz += 0.12 * 1.6 * cos(w5);
                return w;
            }

            Varyings WaterVert(Attributes input)
            {
                Varyings output = (Varyings)0;
                UNITY_SETUP_INSTANCE_ID(input);
                UNITY_TRANSFER_INSTANCE_ID(input, output);
                UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(output);
                VertexPositionInputs positionInputs = GetVertexPositionInputs(input.positionOS.xyz);
                VertexNormalInputs normalInputs = GetVertexNormalInputs(input.normalOS, input.tangentOS);
                output.uv = TRANSFORM_TEX(input.uv, _BaseMap);
                output.uv1 = input.uv1;
                output.normalWS = normalInputs.normalWS;
                output.tangentWS = normalInputs.tangentWS;
                output.bitangentWS = normalInputs.bitangentWS;

                // ---- 顶点波浪位移（世界空间高度场，与片段法线同源）----
                // 岸线减幅：UV1.x = 到岸距离，岸边波浪归零，避免水面爬上石头/漏光。
                WaterWaveData wv = WaterWave(positionInputs.positionWS.xz * _WaveScale, _Time.y * _WaveSpeed);
                half shore = smoothstep(0.0, _ShoreFadeDistance, input.uv1.x);
                float3 displacedWS = positionInputs.positionWS;
                displacedWS.y += wv.h * _WaveAmplitude * _WaveHeightScale * shore;

                output.positionWS = displacedWS;
                output.positionCS = TransformWorldToHClip(displacedWS);
                output.fogFactor = ComputeFogFactor(output.positionCS.z);
                return output;
            }

            half4 WaterFrag(Varyings input) : SV_Target
            {
                UNITY_SETUP_INSTANCE_ID(input);
                UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(input);

                // 屏幕 UV（与 _CameraOpaqueTexture / _CameraDepthTexture 采样约定一致）
                float2 screenUV = input.positionCS.xy / _ScaledScreenParams.xy;

                // ---- 水深：水面到场景的距离（水柱厚度）----
                float sceneEyeDepth = LinearEyeDepth(SampleSceneDepth(screenUV), _ZBufferParams);
                float waterEyeDepth = input.positionCS.w;
                float waterDepth = sceneEyeDepth - waterEyeDepth;

                // ---- 法线：与顶点位移同源的解析梯度 + 法线贴图细节扰动 ----
                half3 geomNormalWS = input.normalWS;
                WaterWaveData wf = WaterWave(input.positionWS.xz * _WaveScale, _Time.y * _WaveSpeed);
                half shore = smoothstep(0.0, _ShoreFadeDistance, input.uv1.x);
                half amp = _WaveAmplitude * _WaveHeightScale * shore;
                half3 waveNormalWS = normalize(half3(-wf.dhdx * amp * _WaveScale, 1.0, -wf.dhdz * amp * _WaveScale));
                half3 normalTS = UnpackNormalScale(SAMPLE_TEXTURE2D(_BumpMap, sampler_BumpMap, input.uv), _BumpScale);
                half3 detailWS = NormalizeNormalPerPixel(TransformTangentToWorld(normalTS,
                    half3x3(input.tangentWS, input.bitangentWS, geomNormalWS)));
                half3 normalWS = NormalizeNormalPerPixel(waveNormalWS + (detailWS - geomNormalWS) * lerp(0.15, 1.0, shore));

                half3 viewDirWS = GetWorldSpaceNormalizeViewDir(input.positionWS);

                // 视空间法线（折射偏移用）+ 世界空间反射方向（反射探针采样用）
                half3 normalVS = TransformWorldToViewDir(normalWS);
                half3 reflectDirWS = reflect(-viewDirWS, normalWS);

                // 屏幕空间 Y 轴方向修正（D3D 原点在左上，视空间 +Y 向上）
                float2 flip = float2(1.0, 1.0);
                #if UNITY_UV_STARTS_AT_TOP
                flip.y = -1.0;
                #endif

                // ---- 折射：沿法线扰动屏幕 UV 采样场景色 ----
                float2 refrOffset = normalVS.xy * flip * _RefractionStrength;
                refrOffset *= saturate(waterDepth / 0.4);   // 浅水处折射减弱，贴岸更平
                half3 refractedColor = SampleSceneColor(screenUV - refrOffset);

                // ---- 反射：屏幕空间平面反射(_WaterReflectionTex) + 反射探针兜底天空 ----
                // SSPR 反射屏幕内几何/天空；屏幕外(alpha=0)处回退到反射探针。
                half perceptualRoughness = 1.0h - _Smoothness;
                half3 probeRefl = GlossyEnvironmentReflection(reflectDirWS, perceptualRoughness, 1.0h);
                float2 reflWobble = normalVS.xy * flip * 0.02;   // 波面法线让倒影随波扭曲
                float4 sspr = SAMPLE_TEXTURE2D(_WaterReflectionTex, sampler_WaterReflectionTex, screenUV + reflWobble);
                half3 reflectedColor = lerp(probeRefl, sspr.rgb, sspr.a) * _ReflectionStrength;

                // ---- Fresnel：掠射角反射更强 ----
                half fresnel = pow(1.0 - saturate(dot(normalWS, viewDirWS)), _FresnelPower);
                fresnel = lerp(_FresnelMin, 1.0, fresnel);

                // ---- 深浅颜色：水柱越厚颜色越深、吸收越强 ----
                half depthFactor = saturate(waterDepth / _DepthDistance);
                half3 waterBody = lerp(_ShallowColor.rgb, _DeepColor.rgb, depthFactor);
                half3 refractedTinted = refractedColor * waterBody;

                // ---- 折射与反射按 Fresnel 混合 ----
                // Keep reflected highlights closer to their source colour.
                half3 reflectionTint = lerp(1.0h.xxx, _BaseColor.rgb, 0.25h);
                half3 color = lerp(refractedTinted * _BaseColor.rgb, reflectedColor * reflectionTint, fresnel);

                #if !defined(_LAKE_FOAM)
                float foamNoise = sin(input.positionWS.x * _FoamNoiseScale + _Time.y * 0.6)
                                * sin(input.positionWS.z * _FoamNoiseScale - _Time.y * 0.4);
                half foam = 1.0 - saturate(waterDepth / _FoamDistance);
                foam += foamNoise * _FoamNoiseStrength;
                foam = smoothstep(0.0, 1.0, foam);
                color = lerp(color, _FoamColor.rgb, foam * _FoamColor.a);
                #endif

                // ---- 主光镜面高光（太阳反光）----
                Light mainLight = GetMainLight(TransformWorldToShadowCoord(input.positionWS));
                half3 halfDir = SafeNormalize(mainLight.direction + viewDirWS);
                half spec = pow(saturate(dot(normalWS, halfDir)), lerp(8.0h, 512.0h, _Smoothness));
                color += mainLight.color * spec * _SpecularStrength * mainLight.shadowAttenuation;

                // ---- 微弱环境光，避免背光处全黑 ----
                half3 ambientGI = SampleSH(normalWS) * 0.1h * _BaseColor.rgb;
                color += ambientGI;

                #if defined(_LAKE_FOAM)
                // World-space intersection distance in metres. Use level zero to keep
                // narrow contact lines intact when looking across the lake.
                float2 xz = input.positionWS.xz;
                float2 shoreUV = (xz - _ShoreRect.xy) * _ShoreRect.zw;
                float dist = SAMPLE_TEXTURE2D_LOD(_ShoreMap, sampler_ShoreMap, shoreUV, 0).r * 4.0;
                float width = max(0.01, _FoamDistance);
                float t = _Time.y * _FoamSpeed;
                float2 uv = xz * (_FoamNoiseScale * 0.025);
                float2 drift = float2(0.014, -0.008) * t;
                float2 flow = SAMPLE_TEXTURE2D(_FoamPattern, sampler_FoamPattern, uv * 0.41 + drift).rb;
                half3 a = SAMPLE_TEXTURE2D(_FoamPattern, sampler_FoamPattern, uv + drift + flow * 0.062).rgb;
                float2 fineUV = float2(uv.x + uv.y, uv.y - uv.x) * 1.42 - drift;
                half3 b = SAMPLE_TEXTURE2D(_FoamPattern, sampler_FoamPattern, fineUV + a.rb * 0.052).rgb;
                float surge = sin(1.65 * t + dot(xz, float2(0.84, 1.31)) + a.r * 3.0);
                float reach = width * max(0.18, 0.78 + surge * 0.16 +
                    _FoamNoiseStrength * (1.55 * flow.x + a.r + 0.5 * b.r - 1.525));
                float u = dist / reach;
                float aa = clamp(fwidth(dist) / reach, 0.02, 0.45);
                half core = 1.0 - smoothstep(0.035, 0.22 + aa, u);
                half lace = smoothstep(0.33, 0.76, a.g * 0.28 + b.g * 0.54 +
                    b.b * 0.38 + a.r * 0.36 + flow.x * 0.26);
                half wash = 1.0 - smoothstep(0.12, 1.0 + aa, u);
                half rim = 1.0 - smoothstep(0.02, 0.13 + aa, abs(u - 0.72));
                half coverage = saturate(core * 0.64 + wash * (lace + 0.09) +
                    rim * smoothstep(0.44, 0.74, b.r) * 0.5);
                // Separate small rafts of foam up close. Keep the original
                // filtered coverage when the waterline occupies only a few pixels.
                half closeUp = 1.0 - smoothstep(4.0, 13.0, distance(_WorldSpaceCameraPos, input.positionWS));
                half patches = smoothstep(0.39, 0.62, flow.x * 0.56 + a.r * 0.44);
                half flecks = smoothstep(0.48, 0.83, b.g * 0.42 + b.b * 0.52 + a.g * 0.39 + a.r * 0.38);
                half contact = 1.0 - smoothstep(0.0, 0.125 + aa, u);
                half sparse = contact * (0.28 + 0.44 * patches) +
                    wash * patches * (flecks + 0.16 * lace) + rim * patches * b.b * 0.32;
                coverage = lerp(coverage, saturate(sparse), closeUp * _FoamBreakup);
                half3 litFoam = _FoamColor.rgb * (0.48h + 0.35h * mainLight.color *
                    saturate(mainLight.direction.y) * mainLight.shadowAttenuation);
                color = lerp(color, litFoam, coverage * _FoamColor.a);
                #endif

                #if defined(LOY_RENDER_DEBUG)
                    UNITY_BRANCH if (_LoyRenderDebugMode != LOY_DEBUG_NONE)
                    {
                        half3 debugColor = LoyGetSurfaceDebugColor(waterBody, 0.0h.xxx, ambientGI,
                            normalWS, _Smoothness, 0.0h, 1.0h);
                        UNITY_BRANCH if (_LoyRenderDebugMode == LOY_DEBUG_SHADOW)
                            debugColor = mainLight.shadowAttenuation.xxx;
                        UNITY_BRANCH if (_LoyRenderDebugMode == LOY_DEBUG_SSAO)
                            debugColor = 1.0h.xxx; // Transparent water is not affected by deferred SSAO.
                        return half4(debugColor, 1.0h);
                    }
                #endif

                // ---- 雾与透明度 ----
                color = MixFog(color, input.fogFactor);
                half alpha = _BaseColor.a;

                return half4(color, alpha);
            }
            ENDHLSL
        }

        Pass
        {
            Name "Meta"
            Tags { "LightMode" = "Meta" }
            Cull Off

            HLSLPROGRAM
            #pragma target 3.0
            #pragma vertex UniversalVertexMeta
            #pragma fragment WaterMetaFrag
            #pragma shader_feature EDITOR_VISUALIZATION

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/UniversalMetaPass.hlsl"

            half4 WaterMetaFrag(Varyings input) : SV_Target
            {
                half3 tint = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, input.uv).rgb * _BaseColor.rgb;
                MetaInput metaInput = (MetaInput)0;
                // Keep the diffuse approximation weak on the transparent water surface.
                metaInput.Albedo = tint * _ShallowColor.rgb * (saturate(_BaseColor.a) * 0.02h);
                return UniversalFragmentMeta(input, metaInput);
            }
            ENDHLSL
        }
    }
}
