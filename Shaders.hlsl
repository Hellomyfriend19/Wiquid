// Liquid Glass shader — HLSL port of the original WebGL2 GLSL pipeline.
//
// Key difference from the browser version: the "background" texture here is the
// REAL desktop, captured behind this window via DXGI Desktop Duplication. Because
// the duplication texture covers the whole monitor (not just this window), all math
// is done in absolute desktop-pixel space, then converted to a 0..1 UV into that
// full texture right before sampling.

cbuffer Uniforms : register(b0)
{
    float4 windowOffset_desktopRes; // xy = this window's top-left position in desktop pixels, zw = desktop resolution
    float4 windowSize_time;         // xy = this window's size in pixels, z = time (seconds), w = unused
    float4 params0;                 // x = refractionStrength, y = edgeThickness, z = chromaticAberration, w = frostedOpacity
    float4 params1;                 // x = grainOpacity, y = cornerRadius, z = shadowOpacity, w = shadowSoftness
    float4 glassColor_pad;          // xyz = glass tint color, w = unused
};

Texture2D u_desktopTexture : register(t0);
SamplerState u_sampler : register(s0);

struct VSOut
{
    float4 pos : SV_POSITION;
    float2 uv  : TEXCOORD0;
};

// Fullscreen triangle, no vertex buffer needed.
VSOut VSMain(uint id : SV_VertexID)
{
    VSOut o;
    float2 pos = float2((id << 1) & 2, id & 2);
    o.uv = pos;
    o.pos = float4(pos * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
    return o;
}

float sdRoundRect(float2 p, float2 b, float r)
{
    float2 d = abs(p) - b + float2(r, r);
    return min(max(d.x, d.y), 0.0) + length(max(d, 0.0)) - r;
}

float noise(float2 co)
{
    return frac(sin(dot(co, float2(12.9898, 78.233))) * 43758.5453);
}

float4 PSMain(VSOut input) : SV_TARGET
{
    float2 windowOffset  = windowOffset_desktopRes.xy;
    float2 desktopRes    = windowOffset_desktopRes.zw;
    float2 windowSize    = windowSize_time.xy;
    float  time          = windowSize_time.z;
    float  mipLevel      = windowSize_time.w;

    float refractionStrength = params0.x;
    float edgeThickness      = params0.y;
    float chromaticAberration = params0.z;
    float frostedOpacity     = params0.w;

    float grainOpacity   = params1.x;
    float cornerRadius   = params1.y;
    float shadowOpacity  = params1.z;
    float shadowSoftness = params1.w;

    float3 glassColorCfg = glassColor_pad.xyz;

    // Pixel position local to this window (glass shape fills the whole window)
    float2 localPixel = input.uv * windowSize;
    float2 p = localPixel - windowSize * 0.5;
    float2 halfSize = windowSize * 0.5;

    // Absolute desktop pixel coordinate — this is what lets us sample the real
    // desktop-behind-window capture at the right spot.
    float2 absPixel = localPixel + windowOffset;
    float2 absUV = absPixel / desktopRes;

    float sd = sdRoundRect(p, halfSize, cornerRadius);

    // Shadow: clipped at the window edge in this v1 (no transparent margin yet).
    float2 shadowOffset = float2(10.0, 16.0);
    float2 pShadow = p - shadowOffset;
    float sdShadow = sdRoundRect(pShadow, halfSize, cornerRadius);

    float4 baseBg = u_desktopTexture.SampleLevel(u_sampler, clamp(absUV, 0.001, 0.999), mipLevel);
    float4 finalColor = baseBg;

    if (sdShadow > 0.0)
    {
        float shadowIntensity = shadowOpacity * exp(-sdShadow / shadowSoftness);
        finalColor.rgb *= (1.0 - shadowIntensity);
    }
    else
    {
        finalColor.rgb *= (1.0 - shadowOpacity);
    }

    if (sd < 0.0)
    {
        float d_edge = -sd;

        float eps = 1.0;
        float sd_dx = sdRoundRect(p + float2(eps, 0.0), halfSize, cornerRadius);
        float sd_dy = sdRoundRect(p + float2(0.0, eps), halfSize, cornerRadius);
        float2 grad = float2(sd_dx - sd, sd_dy - sd) / eps;
        float2 n_dir = (length(grad) > 0.001) ? normalize(grad) : float2(0.0, 0.0);

        float normalized_dist = d_edge / edgeThickness;
        float slope = exp(-normalized_dist) / edgeThickness;

        float borderRim = (d_edge < 4.0) ? (4.0 - d_edge) * 0.12 : 0.0;
        float2 normal2D = -n_dir * (slope * refractionStrength * 120.0 + borderRim * 25.0);

        // Convert the pixel-space displacement into a UV delta in DESKTOP texture space,
        // since that's the texture we're actually sampling from.
        float2 uvOffsetAbs = normal2D / desktopRes;

        float2 uvR = clamp(absUV + uvOffsetAbs * (1.0 + chromaticAberration * 4.0), 0.001, 0.999);
        float2 uvG = clamp(absUV + uvOffsetAbs, 0.001, 0.999);
        float2 uvB = clamp(absUV + uvOffsetAbs * (1.0 - chromaticAberration * 4.0), 0.001, 0.999);

        float r_val = u_desktopTexture.SampleLevel(u_sampler, uvR, mipLevel).r;
        float g_val = u_desktopTexture.SampleLevel(u_sampler, uvG, mipLevel).g;
        float b_val = u_desktopTexture.SampleLevel(u_sampler, uvB, mipLevel).b;
        float3 refractedColor = float3(r_val, g_val, b_val);

        float3 glassColor = lerp(refractedColor, glassColorCfg, frostedOpacity);
        float grain = (noise(absPixel + float2(time * 12.0, time * 12.0)) - 0.5) * grainOpacity;
        glassColor += float3(grain, grain, grain);

        float hairlineEdge = smoothstep(1.5, 0.0, abs(sd));
        glassColor += float3(0.25, 0.25, 0.25) * hairlineEdge;

        finalColor = float4(glassColor, 1.0);
    }

    return finalColor;
}
