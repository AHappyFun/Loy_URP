Shader "Hidden/NeuralClouds/Sun"
{
    Properties
    {
        _NC_Field("Field", 3D) = "black" {}
        _NC_Probes("Probes", 3D) = "black" {}
    }

    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" }
        Cull Off ZWrite Off ZTest Always

        HLSLINCLUDE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

        TEXTURE3D(_NC_Field);
        TEXTURE3D(_NC_Probes);
        float4 _NC_Sun;
        float _NC_Extent;
        float _NC_StrideMeters;
        float _NC_Altitude;

        struct Attributes
        {
            uint vertexID : SV_VertexID;
        };

        struct Varyings
        {
            float4 positionCS : SV_POSITION;
            float2 uv : TEXCOORD0;
        };

        Varyings Vert(Attributes input)
        {
            Varyings output;
            output.positionCS = GetFullScreenTriangleVertexPosition(input.vertexID);
            output.uv = GetFullScreenTriangleTexCoord(input.vertexID);
            return output;
        }
        ENDHLSL

        Pass
        {
            Name "NeuralCloudsSun"
            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment FragSun
            #pragma target 4.5
            #pragma exclude_renderers gles

            // XZ slices projected onto the sea. Advance in multiples of the original stride
            // to keep the sample positions stable.
            float4 FragSun(Varyings input) : SV_Target
            {
                float2 xz = input.uv;
                float3 pos = float3(xz.x, _NC_Altitude / 4096., xz.y);
                float3 ray = _NC_Sun.xyz / float3(12288., 4096., 12288.);
                float first = max(0., (380. - _NC_Altitude) / _NC_Sun.y);
                float tau = 0.;
                float3 p = pos + ray * (first + .5 * _NC_StrideMeters);
                float3 stepVector = ray * _NC_StrideMeters;
                [loop] for (int i = 0; i < 720; i++)
                {
                    if (p.y > .91 || tau >= 36.) break;
                    float gap = (.625 - SAMPLE_TEXTURE3D_LOD(_NC_Probes, sampler_LinearRepeat, p, 0).r) * 2048. - 72.;
                    if (gap >= 2. * _NC_StrideMeters)
                    {
                        p += stepVector * floor(gap / _NC_StrideMeters);
                        continue;
                    }
                    [loop] for (int j = 0; j < 4; j++)
                    {
                        float d = SAMPLE_TEXTURE3D_LOD(_NC_Field, sampler_LinearRepeat, p, 0).r;
                        float rho = max(1.4 * d - .456, .12 * d);
                        tau += rho * _NC_StrideMeters * .072;
                        p += stepVector;
                    }
                }
                float2 light = float2(sqrt(min(1., tau / 36.)), exp(-.55 * tau));
                return float4(light, 0., 1.);
            }
            ENDHLSL
        }
    }
    Fallback Off
}
