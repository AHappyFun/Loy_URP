Shader "Hidden/NeuralClouds/Cloud"
{
    Properties
    {
        _NC_Field("Field", 3D) = "black" {}
        _NC_Fine("Fine", 3D) = "black" {}
        _NC_Probes("Probes", 3D) = "black" {}
        _NC_Shape("Shape", 3D) = "black" {}
        _NC_SunVolume("Sun Volume", 3D) = "black" {}
        _NC_SunBlur("Sun Blur", 3D) = "black" {}
        _NC_NoiseMap("Noise Map", 2D) = "black" {}
        _NC_History("History", 2D) = "black" {}
        _NC_SeaShadow("Sea Shadow", 2D) = "black" {}
        _NC_Source("Source", 2D) = "black" {}
    }

    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" "RenderType" = "Background" "Queue" = "Background" }
        Cull Off ZWrite Off ZTest Always

        HLSLINCLUDE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
        #include "NeuralCloudsNetwork.hlsl"

        TEXTURE3D(_NC_Field);
        TEXTURE3D(_NC_Fine);
        TEXTURE3D(_NC_Probes);
        TEXTURE3D(_NC_Shape);
        TEXTURE3D(_NC_SunVolume);
        TEXTURE3D(_NC_SunBlur);
        TEXTURE2D(_NC_NoiseMap);
        TEXTURE2D(_NC_History);
        TEXTURE2D(_NC_SeaShadow);
        TEXTURE2D(_NC_Source);
        TEXTURE2D(_NC_SceneColor);
        TEXTURE2D(_NC_SceneDepth);

        float4 _NC_CamR;
        float4 _NC_CamU;
        float4 _NC_CamF;
        float4 _NC_PrevR;
        float4 _NC_PrevU;
        float4 _NC_PrevF;
        float4 _NC_Origin;
        float4 _NC_PrevOrigin;
        float4 _NC_Sun;
        float4 _NC_Resolution;
        float4 _NC_Offset;
        float _NC_Dusk;
        float _NC_Warmth;
        float _NC_Time;
        float4 _NC_DetailOffset;
        float4 _NC_Growth;
        float _NC_StepScale;
        float _NC_Jitter;
        float _NC_Reuse;
        float _NC_Split;
        float _NC_OldSplit;
        float _NC_CustomSun;
        float _NC_Focal;
        float _NC_FarClip;
        float _NC_HasDepth;
        float _NC_CloudsOnly;
        float _NC_SceneLight;
        float4 _NC_SceneSun;
        float4 _NC_SceneSky;

        struct Attributes
        {
            uint vertexID : SV_VertexID;
            UNITY_VERTEX_INPUT_INSTANCE_ID
        };

        struct Varyings
        {
            float4 positionCS : SV_POSITION;
            float2 uv : TEXCOORD0;
            UNITY_VERTEX_OUTPUT_STEREO
        };

        Varyings Vert(Attributes input)
        {
            Varyings output;
            UNITY_SETUP_INSTANCE_ID(input);
            UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(output);
            output.positionCS = GetFullScreenTriangleVertexPosition(input.vertexID);
            output.uv = GetFullScreenTriangleTexCoord(input.vertexID);
            return output;
        }

        #define NC_SIZE float3(12288., 4096., 12288.)
        float NC_Sat(float x) { return saturate(x); }
        float NC_Sq(float x) { return x * x; }

        float NC_Hash(float2 p)
        {
            return frac(52.9829189 * frac(dot(p, float2(.06711056, .00583715))));
        }

        float NC_Noise(float2 p)
        {
            return SAMPLE_TEXTURE2D_LOD(_NC_NoiseMap, sampler_LinearRepeat, (p + .5) / 256., 0).r;
        }

        // Strands of thin ice above the cumulus layer, projected on a high sky dome.
        float NC_Cirrus(float3 rd)
        {
            float2 p = rd.xz / (.12 + max(0., rd.y));
            p.x *= 1. - 2. * _NC_Dusk;
            float2 a = float2(.93 * p.x - .37 * p.y, .37 * p.x + .93 * p.y) * float2(1.48, 4.8);
            p = a;
            float morning = _NC_Dusk * (1. - _NC_Warmth);
            if (morning > 0.)
            {
                p = float2(.64 * p.x - .77 * p.y + 1.32, .77 * p.x + .64 * p.y + .8);
                p += morning * float2(1.6, 2.8) * NC_Noise(p * .38);
            }
            float2 wind = float2(_NC_Time * .016, 0.);
            p += float2(1.12, 1.47) * NC_Noise(.68 * p + wind) + .38 * NC_Noise(1.43 * p);
            float f = NC_Noise(p);
            p.x *= .62;
            f += .47 * NC_Noise(p * 3.15 + wind) + .26 * NC_Noise(p * 7.8) + .15 * NC_Noise(p * 16.) + .085 * NC_Noise(p * 32.);
            return smoothstep(1.038 - .224 * _NC_Dusk * _NC_Warmth, 1.75 - .212 * _NC_Dusk * _NC_Warmth, f) * smoothstep(.012, .24, rd.y);
        }

        float3 NC_AirLight(float3 rd, float mu, float3 air)
        {
            float y = max(rd.y, 0.);
            float3 middle = lerp(float3(.217, .447, .742), float3(.353, .465, .644), _NC_Warmth);
            float3 top = lerp(float3(.059, .194, .409), float3(.159, .261, .414), _NC_Warmth);
            float3 blue = lerp(middle, top, smoothstep(.06, .9, y));
            blue = lerp(air, blue, 1. - exp(-y * 6.7));
            float haze = pow(max(mu, 0.), 6.);
            blue += float3(.051, .033, .024) * haze + float3(.19, .122, .06) * _NC_Dusk * _NC_Warmth * pow(max(mu, 0.), 15.);
            float3 lower = lerp(float3(.39, .557, .746), float3(.469, .45, .455), _NC_Warmth);
            return min(float3(1., 1., 1.), lerp(blue, lower, smoothstep(0., .48, -rd.y)));
        }

        // A uniform molecular component plus an aerosol layer with a 1.75 km
        // scale height. Integrate along the actual slanted ray to either surface.
        float3 NC_Aerial(float3 color, float3 light, float d, float slope)
        {
            float dz = d * slope / 1750.;
            float mean = exp(-_NC_Origin.y / 1750.) * (abs(dz) < .001 ? 1. - .5 * dz : (1. - exp(-dz)) / dz);
            float trans = exp(-d * (.000033 + .000075 * mean));
            return sqrt(lerp(light * light, color * color, trans));
        }

        float3 NC_Sky(float3 rd, float mu, float3 blue)
        {
            float haze = pow(max(mu, 0.), 6.);
            float wisps = NC_Cirrus(rd);
            blue = lerp(blue, lerp(float3(.985, .973, .943), float3(1., .867, .755), _NC_Warmth), wisps * (.57 + .4 * haze));
            float d2 = max(0., 2. - 2. * mu);
            float3 halo = float3(1., .86, .65) * (.010 / (.064 + d2) + .000024 / (.00065 + d2)) * smoothstep(0., .092, rd.y);
            return min(float3(.995, .965, .911), blue + halo) + float3(2.2, 1.96, 1.64) * (1. - smoothstep(.000025, .000053, d2));
        }

        float3 NC_Water(float3 rd, float mu, float3 air, float seaDist)
        {
            float2 p = _NC_Origin.xz + rd.xz * seaDist;
            float2 seaUV = p / NC_SIZE.xz;
            float shade = SAMPLE_TEXTURE2D_LOD(_NC_SeaShadow, sampler_LinearRepeat, seaUV, 1.05).g;
            float penumbra = SAMPLE_TEXTURE2D_LOD(_NC_SeaShadow, sampler_LinearRepeat, seaUV, 2.55).g;
            float light = lerp(shade, penumbra, .45);

            float2 wind = float2(_NC_Time * .44, _NC_Time * .16);
            float2 uv = p * float2(.065, .20);
            // Short crests ride on a slower swell. Let the smallest ripples
            // converge on their average as their projection falls below a pixel.
            float2 swell = float2(NC_Noise(uv * .049 + wind * .07), NC_Noise(uv * .11 - wind * .13));
            uv += swell * 2.;
            float footprint = seaDist / (_NC_Resolution.y * _NC_Focal);
            float ripples = NC_Noise(uv * .94 + wind) * .62 + NC_Noise(uv * 2.5 - wind * 1.7) * .38;
            float n = .19 * swell.x + .22 * swell.y + .28 * NC_Noise(uv * .37 - wind * .46)
                + lerp(ripples, .5, smoothstep(3., 16., footprint)) * .31;
            float slope = clamp(-rd.y, 0., 1.);
            float fresnel = pow(1. - slope, 5.);
            float3 base = lerp(float3(.065, .235, .411), float3(.264, .425, .614), fresnel);
            base = lerp(base, float3(.295, .4, .472), _NC_Dusk * .65);
            base *= .675 + .4 * light + .61 * (n - .5);
            base += float3(.012, .022, .057) * (1. - light) * (1. - _NC_Warmth);
            // The sun's reflection spreads vertically on the projected wave field.
            float crossSun = dot(rd.xz, float2(_NC_Sun.z, -_NC_Sun.x));
            if (_NC_Dusk > 0. && _NC_Warmth < 1.)
            {
                // The low sun glints on a narrow band of wave crests. The cloud
                // shadow map cuts off this reflection as the camera moves left.
                float path = exp(-NC_Sq(crossSun) / (.006 + .016 * slope) - 1.85 * NC_Sq(slope - _NC_Sun.y));
                float sparkle = smoothstep(.373, .698, n);
                float flux = light * path * (.179 + 1.89 * sparkle);
                float3 sunlit = float3(1.47, .868, .316);
                base += sunlit * flux;
                base += float3(.091, .105, .126) * smoothstep(.458, .68, n);
                return NC_Aerial(base, air, seaDist, rd.y);
            }
            float3 refl = reflect(rd, float3(0., 1., 0.));
            float glint = clamp(dot(refl, _NC_Sun.xyz), 0., 1.);
            float rough = exp(-max(0., 1. - glint) * 47.);
            float across = exp(-NC_Sq(crossSun) / (.011 + .042 * slope));
            float lobe = across * exp(-NC_Sq(refl.y - _NC_Sun.y) * 3.3);
            float flecks = smoothstep(.56 - .15 * lobe, .79 - .18 * lobe, n);
            float3 reflected = lerp(float3(.96, .953, .92), float3(1., .833, .59), _NC_Warmth);
            base += reflected * (.04 * flecks + light * (flecks * (.091 + 1.08 * lobe + .2 * rough) + .095 * rough + .073 * lobe));
            return NC_Aerial(base, air, seaDist, rd.y);
        }

        float NC_Density(float3 p)
        {
            float d = SAMPLE_TEXTURE3D_LOD(_NC_Field, sampler_LinearRepeat, p / NC_SIZE, 0).r;
            if (d < .0001) return 0.;
            // Modulate density inside the baked envelope without displacing the probes.
            if (_NC_Growth.w > 0.)
            {
                // Two different flows break up dense cores without moving the baked coordinates.
                // Integer repeat counts keep both fields continuous when wind wraps.
                float3 uvw = p / 12288.;
                float broad = SAMPLE_TEXTURE3D_LOD(_NC_Fine, sampler_LinearRepeat,
                    uvw * 2. - _NC_Growth.xyz, 0).r;
                float local = SAMPLE_TEXTURE3D_LOD(_NC_Fine, sampler_LinearRepeat,
                    uvw.zxy * 5. + _NC_Growth.yzx + .37, 0).r;
                float moisture = lerp(broad, local, .38);
                float coverage = smoothstep(.32, .59, moisture);
                float grown = saturate(d * 1.25) * coverage;
                d = lerp(d, grown, saturate(_NC_Growth.w));
            }
            float3 detailUV = p * (20. / 12288.) - _NC_DetailOffset.xyz;
            float r = SAMPLE_TEXTURE3D_LOD(_NC_Fine, sampler_LinearRepeat, detailUV, 0).r;
            return NC_Sat(1.4 * d - .84 * r);
        }

        float NC_SunDepth(float3 p, float seed)
        {
            float3 q = (p + _NC_Sun.xyz * 420.) / NC_SIZE;
            float tail = _NC_CustomSun > 0.5
                ? SAMPLE_TEXTURE3D_LOD(_NC_SunVolume, sampler_LinearRepeat, q.xzy, 0).r
                : SAMPLE_TEXTURE3D_LOD(_NC_Probes, sampler_LinearRepeat, q, 0).g;
            float tau = 36. * tail * tail;
            // Five stratified taps. The shortest interval is nearest the scatterer.
            [loop] for (int i = 0; i < 5; i++)
            {
                float lo = NC_Sq((float)i) * 16.8;
                float hi = NC_Sq((float)(i + 1)) * 16.8;
                float d = NC_Density(p + _NC_Sun.xyz * lerp(lo, hi, seed));
                // Pair each stratum with its opposite jitter for smoother penumbrae.
                if (_NC_StepScale < .75)
                    d = .5 * (d + NC_Density(p + _NC_Sun.xyz * lerp(lo, hi, 1. - seed)));
                tau += d * (hi - lo) * .072;
                seed = frac(seed + .61803399);
            }
            return tau;
        }

        float NC_HG(float mu, float g)
        {
            float d = 1. + g * g - 2. * g * mu;
            return (1. - g * g) * rsqrt(d) / d;
        }
        ENDHLSL

        Pass
        {
            Name "NeuralClouds"
            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment FragCloud
            #pragma target 4.5
            #pragma exclude_renderers gles

            float4 FragCloud(Varyings input) : SV_Target
            {
                UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(input);
                float2 uv = input.uv;
                float2 fc = uv * _NC_Resolution.xy;
                float aspect = _NC_Resolution.x / _NC_Resolution.y;
                float2 xy = (uv - .5 + _NC_Offset.xy / _NC_Resolution.xy) * float2(aspect, 1.);
                float3 rd = normalize(_NC_CamR.xyz * xy.x + _NC_CamU.xyz * xy.y + _NC_CamF.xyz);
                float3 origin = _NC_Origin.xyz;
                float3 sun = _NC_Sun.xyz;
                float wall = clamp(dot(rd, sun), -1., 1.);
                float mu = wall;
                float hg2 = .9 * NC_HG(mu, .78) + .1 * NC_HG(mu, -.24);
                float angle = sqrt(.5 * (1. - mu));
                float glow = pow(max(mu, 0.), 12.);
                float dusk = _NC_Dusk;
                float warmth = _NC_Warmth;
                // At dawn the lower sun uses its own shadow volume.
                float morning = dusk * (1. - warmth);
                float seaDist = origin.y / max(-rd.y, 1e-6);
                float3 air = lerp(float3(.742, .837, .916), float3(.824, .79, .736), dusk)
                    + float3(.147, .099, .059) * glow;
                float split = _NC_Split;
                if (_NC_CustomSun > 0.5) air = lerp(air, float3(.973, .809, .612), warmth);
                float slope = abs(rd.y) < 1e-6 ? 1e-6 : rd.y;
                float2 slab = (float2(344., 4040.) - origin.y) / slope;
                float end = min(min(30000., seaDist), max(slab.x, slab.y));
                float t = max(0., min(slab.x, slab.y));
                float xi = frac(NC_Hash(fc) + _NC_Jitter);
                float lightSeed = frac(NC_Hash(fc.yx + 27.) + frac(_NC_Jitter * 3.));
                float T = 1.;
                float z = 0.;
                float3 sum = float3(0., 0., 0.);
                float3 sunColor = lerp(float3(1., .831, .607), float3(1., .742, .487), dusk);
                float3 diffuse = lerp(float3(1.05, .899, .717), float3(1.04, .778, .58), dusk);
                float3 skylight = lerp(float3(.8, .88, 1.08), float3(.935, .91, .936), dusk);
                if (_NC_SceneLight > 0.5)
                {
                    // Scene lighting mode (no NeuralCloudsTimeline): follow the scene's directional light and ambient.
                    float3 sc = sun.y > 0. ? max(_NC_SceneSun.rgb, 0.) : float3(0., 0., 0.);
                    sunColor = sc;
                    diffuse = sc * float3(1.05, 1.08, 1.18);
                    skylight = max(_NC_SceneSky.rgb, 0.) * 4.;
                }
                if (_NC_CustomSun > 0.5)
                {
                    sunColor *= lerp(float3(1., 1., 1.), float3(1.42, .82, .36), warmth);
                    diffuse *= lerp(float3(1., 1., 1.), float3(1.44, .89, .44), warmth);
                    skylight *= lerp(float3(1., 1., 1.), float3(1.09, .995, .96), warmth);
                }
                if (morning > 0.)
                {
                    sunColor *= float3(1.45, 1.05, .76);
                    diffuse *= float3(1.04, .96, .85);
                }
                float3 ambient = lerp(float3(.0013, .006, .039), float3(.026, .037, .058), dusk);
                if (_NC_SceneLight > 0.5) ambient = max(_NC_SceneSky.rgb, 0.) * .05;
                float3 scatteredSun = diffuse * .53;
                float3 scatteredSky = skylight * .94;
                scatteredSky *= 1. - .22 * morning;
                scatteredSun *= lerp(float3(1., 1., 1.), float3(.68, .74, .82), morning);

                [loop] for (int i = 0; i < 440; i++)
                {
                    if (t >= end || T < .003) break;
                    float3 start = origin + t * rd;
                    float4 a = SAMPLE_TEXTURE3D_LOD(_NC_Probes, sampler_LinearRepeat, start / NC_SIZE, 0);
                    float distanceToCloud = (.625 - a.x) * 2048.;
                    float stepSize = min(end - t, _NC_StepScale * clamp(8. + .0048 * t, 9., 94.));
                    if (distanceToCloud > 72. + min(52., stepSize))
                    {
                        t += distanceToCloud - 72.;
                        continue;
                    }
                    float3 p = start + rd * (xi * stepSize);
                    t += stepSize;
                    float rho = NC_Density(p);
                    if (rho <= .0004) continue;
                    float tau = NC_SunDepth(p, lightSeed);
                    float direct = hg2 * exp(-tau);
                    float3 source = ambient + sunColor * direct * .48;
                    if (uv.x >= split)
                    {
                        a = SAMPLE_TEXTURE3D_LOD(_NC_Probes, sampler_LinearRepeat, p / NC_SIZE, 0);
                        if (_NC_CustomSun > 0.5)
                            a.ba = SAMPLE_TEXTURE3D_LOD(_NC_SunBlur, sampler_LinearRepeat, (p / NC_SIZE).xzy, 0).rg;
                        float4 f0 = float4(1. / (1. + tau), a.b, a.a, NC_Sat((a.r - .59) * 4.));
                        float4 f1 = float4(rho, p.y / NC_SIZE.y, angle, sun.y);
                        float4 shapeInfo = SAMPLE_TEXTURE3D_LOD(_NC_Shape, sampler_LinearRepeat, p / NC_SIZE, 0);
                        float3 shSlope = shapeInfo.xyz - .5;
                        float4 f2 = float4(dot(shSlope, sun), dot(shSlope, rd), shSlope.y, shapeInfo.w);
                        float2 bounce = NC_Indirect(f0, f1, f2);
                        source += scatteredSun * bounce.x + scatteredSky * bounce.y;
                    }
                    float opacity = 1. - exp(-rho * stepSize * .072);
                    float w = T * opacity;
                    sum += source * w;
                    z += w * (t - .5 * stepSize);
                    T *= 1. - opacity;
                    lightSeed = frac(lightSeed + .382);
                }

                float alpha = 1. - T;
                float cloudDist = z / max(.0001, alpha);
                float3 clouds = sqrt(1. - exp(-1.48 * sum / max(.0001, alpha)));
                float highlight = smoothstep(.49, .91, clouds.r);
                clouds += lerp(float3(-.016, -.005, .019), float3(.027, .022, .013), highlight) * (1. - dusk);
                clouds += lerp(float3(-.01, -.005, .018), float3(.026, .021, .018), highlight) * dusk;
                if (_NC_CustomSun > 0.5) clouds += float3(.049, .009, -.055) * warmth * (.24 + .76 * highlight);

                float3 rgb;
                float outAlpha;
                float depth;
                if (_NC_CloudsOnly > 0.5)
                {
                    // Clouds only: premultiplied cloud colour (display space), transmittance in alpha.
                    rgb = clouds * alpha;
                    if (morning > 0.)
                    {
                        rgb += float3(.29, .176, .061) * smoothstep(.67, 1.04, clouds.r) * alpha;
                        rgb -= float3(.035, .018, .025) * alpha * (1. - highlight);
                    }
                    outAlpha = T;
                    depth = cloudDist;
                }
                else
                {
                    float3 medium = NC_AirLight(rd, mu, air);
                    float3 background = medium;
                    if (T > .003 || cloudDist > 18000.)
                        background = rd.y >= 0. ? NC_Sky(rd, mu, medium) : NC_Water(rd, mu, medium, seaDist);
                    float nearSky = (1. - warmth) * (1. - smoothstep(2000., 13500., cloudDist));
                    float3 skyFill = lerp(float3(.174, .441, .63), float3(.047, .289, .771), smoothstep(-.08, .27, rd.y));
                    skyFill = lerp(skyFill, float3(.475, .554, .654), morning);
                    float3 localAir = lerp(medium, skyFill, nearSky);
                    clouds = NC_Aerial(clouds, localAir, cloudDist, rd.y);
                    clouds = lerp(clouds, background, smoothstep(18000., 30000., cloudDist));
                    rgb = lerp(clouds, min(background, float3(2., 2., 2.)), T);
                    rgb += float3(1., .817, .612) * pow(max(0., mu), 65.) * (.053 + dusk * .083) * lerp(1., T, morning);

                    float sunSpot = 1. - smoothstep(.000028, .000054, 2. - 2. * mu);
                    if (morning > 0.)
                    {
                        rgb += float3(.29, .176, .061) * smoothstep(.67, 1.04, clouds.r) * alpha;
                        rgb -= float3(.035, .018, .025) * alpha * (1. - highlight);
                    }
                    float3 peak = lerp(float3(.951, .899, .83), float3(.997, .877, .726), morning);
                    float3 shoulder = lerp(peak, float3(.84, .789, .722) + .1 * pow(max(0., mu), 128.), T);
                    if (morning > 0. && rd.y < 0.) shoulder += T * float3(.24, .23, .154);
                    float3 highlights = max(float3(0., 0., 0.), rgb - shoulder);
                    rgb += dusk * (1. - sunSpot) * (.048 * (1. - exp(-highlights / .048)) - highlights);
                    float luminous = smoothstep(.81, 1.13, dot(rgb, float3(.32, .55, .13)));
                    luminous += smoothstep(1.8, 7., sum.r) * .55;
                    luminous += morning * 2.38 * alpha * smoothstep(.81, 1.04, clouds.r);
                    luminous += morning * T * pow(max(mu, 0.), 145.) * 2.9;
                    outAlpha = luminous;
                    rgb = min(rgb, float3(1.35, 1.35, 1.35));
                    depth = lerp(min(seaDist, 60000.), cloudDist, smoothstep(.025, .5, alpha));
                }
                // Reproject the depth of the visible scattering lobe to the last camera.
                float3 delta = (origin - _NC_PrevOrigin.xyz) + depth * rd;
                float3 pc = float3(dot(_NC_PrevR.xyz, delta), dot(_NC_PrevU.xyz, delta), dot(_NC_PrevF.xyz, delta));
                pc.xy *= dot(_NC_PrevF.xyz, _NC_PrevF.xyz);
                float2 last = .5 + pc.xy / max(.1, pc.z) / float2(aspect, 1.) - _NC_Offset.xy / _NC_Resolution.xy;
                float weight = _NC_Reuse;
                if (weight <= 0. || pc.z <= 0. || any(last < float2(0., 0.)) || any(last > float2(1., 1.)) ||
                    ((last.x >= _NC_OldSplit) != (uv.x >= split)))
                    return float4(rgb, outAlpha);
                float4 old = SAMPLE_TEXTURE2D_LOD(_NC_History, sampler_LinearClamp, last, 0);
                float dd = length(old.rgb - rgb);
                weight *= 1. - .72 * smoothstep(.25, .59, dd);
                if (weight <= 0.)
                    return float4(rgb, outAlpha);
                return lerp(float4(rgb, outAlpha), old, weight);
            }
            ENDHLSL
        }

        Pass
        {
            Name "Finish"
            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment FragFinish
            #pragma target 4.5
            #pragma exclude_renderers gles

            float4 FragFinish(Varyings input) : SV_Target
            {
                UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(input);
                float2 uv = input.uv;
                float2 px = 1. / _NC_Resolution.xy;
                if (_NC_CloudsOnly > 0.5)
                {
                    // Keep scene geometry; composite the cloud layer over the existing background.
                    if (_NC_HasDepth > 0.5)
                    {
                        float rawD = SAMPLE_TEXTURE2D_LOD(_NC_SceneDepth, sampler_LinearClamp, uv, 0).r;
                        if (LinearEyeDepth(rawD, _ZBufferParams) < _NC_FarClip * 0.99)
                            return float4(SAMPLE_TEXTURE2D_LOD(_NC_SceneColor, sampler_LinearClamp, uv, 0).rgb, 1.);
                    }
                    float4 src = SAMPLE_TEXTURE2D_LOD(_NC_Source, sampler_LinearClamp, uv, 0);
                    float3 sceneLin = SAMPLE_TEXTURE2D_LOD(_NC_SceneColor, sampler_LinearClamp, uv, 0).rgb;
                    float3 sceneDisp = sceneLin <= 0.0031308 ? sceneLin * 12.92 : 1.055 * pow(max(sceneLin, 0.), 1. / 2.4) - 0.055;
                    float3 comp = max(sceneDisp * src.a + src.rgb, 0.);
                    comp = comp <= 0.04045 ? comp / 12.92 : pow((comp + 0.055) / 1.055, 2.4);
                    return float4(comp, 1.);
                }
                float3 rgb = SAMPLE_TEXTURE2D_LOD(_NC_Source, sampler_LinearClamp, uv, 0).rgb;
                float3 blurred = (SAMPLE_TEXTURE2D_LOD(_NC_Source, sampler_LinearClamp, uv + px, 0).rgb
                    + SAMPLE_TEXTURE2D_LOD(_NC_Source, sampler_LinearClamp, uv - px, 0).rgb
                    + SAMPLE_TEXTURE2D_LOD(_NC_Source, sampler_LinearClamp, uv + px * float2(1., -1.), 0).rgb
                    + SAMPLE_TEXTURE2D_LOD(_NC_Source, sampler_LinearClamp, uv + px * float2(-1., 1.), 0).rgb) * .25;
                rgb += .34 * (rgb - blurred);
                rgb *= 1.016 - .13 * dot(uv - .5, uv - .5);
                float2 fc = uv * _NC_Resolution.xy;
                float grain = frac(52.9829189 * frac(dot(fc, float2(.06711056, .00583715))));
                rgb += (grain - .5) / 255.;
                // The reference outputs display-referred values straight to the canvas.
                // URP's final blit encodes linear -> sRGB, so convert here to keep the look.
                rgb = max(rgb, 0.);
                rgb = rgb <= 0.04045 ? rgb / 12.92 : pow((rgb + 0.055) / 1.055, 2.4);
                // Keep scene geometry: only sky pixels (depth == far) are replaced by the clouds.
                if (_NC_HasDepth > 0.5)
                {
                    float rawDepth = SAMPLE_TEXTURE2D_LOD(_NC_SceneDepth, sampler_LinearClamp, uv, 0).r;
                    float eyeDepth = LinearEyeDepth(rawDepth, _ZBufferParams);
                    if (eyeDepth < _NC_FarClip * 0.99)
                        return float4(SAMPLE_TEXTURE2D_LOD(_NC_SceneColor, sampler_LinearClamp, uv, 0).rgb, 1.);
                }
                return float4(rgb, 1.);
            }
            ENDHLSL
        }
    }
    Fallback Off
}
