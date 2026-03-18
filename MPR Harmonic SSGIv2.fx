/**
 * =============================================================================
 * MPR Harmonic SSGI -(The Master Compendium Edition)
 * =============================================================================
 * Copyright (c) 2026 Wrench & Must Play Reviews
 * * * CONCEPT & ARCHITECTURE: 
 * Novel Acoustic Wavefront / Fluid Light Synthesis algorithm designed by Wrench.
 * Simulates global illumination using continuous luma-driven harmonic frequencies.
 * * * INTEGRATIONS:
 * Includes MPR Doom Depth Engine (Real & Scalable Fake Luma Depth) with Distance 
 * Fade for broken skyboxes, and dynamic Radiosity Bloom softening. Tone Repair 
 * removed for manual integration.
 * =============================================================================
 */

#include "ReShade.fxh"

// ------------------------------------------------------------------------------------------------
// 1. TEXTURES & SAMPLERS
// ------------------------------------------------------------------------------------------------

texture texColorMips { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
sampler sColorMips { Texture = texColorMips; AddressU = CLAMP; AddressV = CLAMP; MagFilter = LINEAR; MinFilter = LINEAR; };

texture texGIHits { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
sampler sGIHits { Texture = texGIHits; AddressU = CLAMP; AddressV = CLAMP; MagFilter = LINEAR; MinFilter = LINEAR; };
texture texBounceDown { Width = BUFFER_WIDTH / 4; Height = BUFFER_HEIGHT / 4; Format = RGBA16F; };
sampler sBounceDown { Texture = texBounceDown; AddressU = CLAMP; AddressV = CLAMP; MagFilter = LINEAR; MinFilter = LINEAR; };
texture texBounceUp { Width = BUFFER_WIDTH / 2; Height = BUFFER_HEIGHT / 2; Format = RGBA16F; };
sampler sBounceUp { Texture = texBounceUp; AddressU = CLAMP; AddressV = CLAMP; MagFilter = LINEAR; MinFilter = LINEAR; };

// ------------------------------------------------------------------------------------------------
// 2. UI: GLOBAL SWITCHES
// ------------------------------------------------------------------------------------------------

uniform int u_debug_mode <
    ui_category = "1. Global Switches";
    ui_type = "combo";
    ui_label = "Debug View";
    ui_items = "Final Image\0RAW Harmonic Hits\0Denoised Radiosity\0Denoised Structural Occlusion\0";
> = 0;
uniform bool bPureLightReprojection < ui_category = "1. Global Switches"; ui_label = "Mode: Pure Light (Albedo Override)"; > = false;
uniform int iLightSuperRes < 
    ui_category = "1. Global Switches";
    ui_type = "combo";
    ui_label = "Harmonic Probes per Pixel";
    ui_items = "1x\0 4x\0 8x\0 16x (Recommended)\0";
> = 3;
uniform float fInputGamma < ui_category = "1. Global Switches"; ui_type = "slider"; ui_min = 1.0; ui_max = 3.0; > = 2.2;

// ------------------------------------------------------------------------------------------------
// UI: THE HARMONIC SSGI CORE
// ------------------------------------------------------------------------------------------------

uniform float fWaveFrequency < ui_category = "2. Harmonic SSGI Core"; ui_type = "slider"; ui_label = "Wave Pitch"; ui_min = 1.0; ui_max = 100.0; > = 20.0;
uniform float fWaveAmplitude < ui_category = "2. Harmonic SSGI Core"; ui_type = "slider"; ui_label = "Wave Spread"; ui_min = 0.0; ui_max = 5.0; > = 1.5;
uniform int iRaySteps < ui_category = "2. Harmonic SSGI Core"; ui_type = "slider"; ui_label = "Propagation Steps"; ui_min = 1; ui_max = 24; > = 8;
uniform float fRayStepSize < ui_category = "2. Harmonic SSGI Core"; ui_type = "slider"; ui_label = "Stride Length (Pixels)"; ui_min = 1.0; ui_max = 20.0; > = 5.0;
uniform float fEmitterThreshold < ui_category = "2. Harmonic SSGI Core"; ui_type = "slider"; ui_label = "Min Light Source Luma (Emitters)"; ui_min = 0.0; ui_max = 1.0; > = 0.5;
uniform float fEmitterSoftness < ui_category = "2. Harmonic SSGI Core"; ui_type = "slider"; ui_label = "Emitter Fade Smoothness"; ui_min = 0.001; ui_max = 1.0; > = 0.2;

// ------------------------------------------------------------------------------------------------
// UI: LIGHTING OUTPUT & BLENDING
// ------------------------------------------------------------------------------------------------
uniform float fBounceMultiplier < ui_category = "3. Lighting Output & Blending"; ui_type = "slider"; ui_label = "Bounce Brightness"; ui_min = 0.0; ui_max = 20.0; > = 5.0;
uniform float fBounceSaturation < ui_category = "3. Lighting Output & Blending"; ui_type = "slider"; ui_label = "Bounce Color Saturation"; ui_min = 0.0; ui_max = 5.0; > = 2.0;
uniform float fRadiosityBloom < ui_category = "3. Lighting Output & Blending"; ui_type = "slider"; ui_label = "Radiosity Bloom (Air Glow)"; ui_min = 0.0; ui_max = 5.0; > = 0.5;
uniform float fBloomSoftness < ui_category = "3. Lighting Output & Blending"; ui_type = "slider"; ui_label = "Bloom Smooth Fade (De-concentrate)"; ui_min = 0.01; ui_max = 1.0; > = 0.5;
uniform int iGIBlendMode < ui_category = "3. Lighting Output & Blending"; ui_type = "combo"; ui_label = "GI Blend Mode"; ui_items = "Physical Additive (Default)\0Screen (Softer)\0Lighten (Subtle)\0"; > = 0;
uniform bool bEnableWaveAO < ui_category = "3. Lighting Output & Blending"; ui_label = "Enable Structural Occlusion"; > = true;
uniform float fWaveAOStrength < ui_category = "3. Lighting Output & Blending"; ui_type = "slider"; ui_label = "Structural Occlusion Strength"; ui_min = 0.0; ui_max = 3.0; > = 1.0;

// ------------------------------------------------------------------------------------------------
// UI: DENOISER & DOOM DEPTH ENGINE
// ------------------------------------------------------------------------------------------------
uniform float fDenoiserSpread < ui_category = "4. Spatial Denoiser"; ui_type = "slider"; ui_label = "Denoiser Blur Radius"; ui_min = 0.0; ui_max = 10.0; > = 2.0;

uniform bool bUseDepthBuffer < ui_category = "5. Doom Depth Engine"; ui_label = "Use Depth Buffer (Master Switch)"; > = false; 
uniform bool bForceDoomLayers < ui_category = "5. Doom Depth Engine"; ui_label = "Force Fake Depth (Luma Based)"; > = true; 
uniform float fFakeDepthScale < ui_category = "5. Doom Depth Engine"; ui_type = "slider"; ui_label = "Fake Depth Reach"; ui_min = 0.1; ui_max = 5.0; > = 1.0;
uniform float fDepthMultiplier < ui_category = "5. Doom Depth Engine"; ui_type = "drag"; ui_label = "Real Depth Scale"; ui_min = 0.01; ui_max = 10.0; > = 1.0;
uniform float fDepthCompression < ui_category = "5. Doom Depth Engine"; ui_type = "slider"; ui_label = "Depth Range Squash"; ui_min = 0.001; ui_max = 1.0; > = 1.0;
uniform bool bFlipDepth < ui_category = "5. Doom Depth Engine"; ui_label = "Invert Z-Buffer"; > = true;
uniform float fDepthFadeStart < ui_category = "5. Doom Depth Engine"; ui_type = "slider"; ui_label = "GI Distance Fade Start (Near)"; ui_min = 0.0; ui_max = 1.0; > = 0.8;
uniform float fDepthFadeEnd < ui_category = "5. Doom Depth Engine"; ui_type = "slider"; ui_label = "GI Distance Fade End (Fix Broken Skyboxes)"; ui_min = 0.0; ui_max = 1.0; > = 0.99;

// =============================================================================
// 3. HELPER FUNCTIONS
// =============================================================================

float getLuminance(float3 rgb) { return dot(rgb, float3(0.2126, 0.7152, 0.0722)); }
float3 ToLinear(float3 sRGB) { return pow(max(sRGB, 0.0), fInputGamma); }
float3 ToGamma(float3 linearRGB) { return pow(max(linearRGB, 0.0), 1.0 / fInputGamma); }

// Integrated TrueLight Doom Depth Engine
float GetSmoothDepth(float2 uv) {
    if (bForceDoomLayers) {
        float3 color = tex2Dlod(sColorMips, float4(uv, 0.0, 0.0)).rgb;
        float luma = getLuminance(color);
        return saturate(luma * fFakeDepthScale);
    }
    
    if (!bUseDepthBuffer) return 1.0;
    
    float d = ReShade::GetLinearizedDepth(uv);
    if (bFlipDepth) d = 1.0 - d;
    d = pow(max(0.0, d), fDepthCompression) * fDepthMultiplier;
    
    // Safety clamp to ensure SSGI raymarching doesn't break
    return max(0.0001, d);
}

float3 GetNormalMap(float2 uv) {
    float2 px = float2(1.0 / BUFFER_WIDTH, 1.0 / BUFFER_HEIGHT);
    float d_t = GetSmoothDepth(uv + float2(0, -px.y));
    float d_b = GetSmoothDepth(uv + float2(0, px.y));
    float d_l = GetSmoothDepth(uv + float2(-px.x, 0));
    float d_r = GetSmoothDepth(uv + float2(px.x, 0));
    return normalize(float3(d_r - d_l, d_b - d_t, 0.1)); 
}

float GetIGN(float2 uv) {
    float3 magic = float3(0.06711056, 0.00583715, 52.9829189);
    return frac(magic.z * frac(dot(uv * float2(BUFFER_WIDTH, BUFFER_HEIGHT), magic.xy)));
}

// =============================================================================
// 4. SHADERS 
// =============================================================================

float4 PSCopyToMips(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target { return tex2D(ReShade::BackBuffer, uv); }

// PASS 2: HARMONIC 3D SCANNER
float4 PSHarmonicScan(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target {
    float2 px = float2(1.0 / BUFFER_WIDTH, 1.0 / BUFFER_HEIGHT);
    float3 localColor = tex2Dlod(sColorMips, float4(uv, 0.0, 0.0)).rgb;
    float baseLuma = getLuminance(localColor);
    float startDepth = GetSmoothDepth(uv);
    float3 normal = GetNormalMap(uv);
    int samples = (iLightSuperRes == 0) ? 1 : ((iLightSuperRes == 1) ? 4 : ((iLightSuperRes == 2) ? 8 : 16));
    float3 totalBounceColor = 0.0;
    float validHits = 0.0;
    float totalAO = 0.0;

    float spatialJitter = GetIGN(uv) * 6.28318;
    float base_wave = (baseLuma * fWaveFrequency * 6.28318) + spatialJitter;
    for (int i = 0; i < samples; i++) {
        float theta = float(i) * 2.3999632;
        float w_x = cos(base_wave + theta);
        float w_y = sin(base_wave + theta);
        
        float3 waveTangent = float3(w_x, w_y, -0.5) * fWaveAmplitude;
        float3 rayDir3D = normalize(normal + waveTangent); 

        float3 rayPos = float3(uv, startDepth);
        rayPos += rayDir3D * float3(px, 0.001) * 3.0;
        float3 rayStep = rayDir3D * float3(px * fRayStepSize, 0.01 * fRayStepSize);

        bool hitGeo = false;
        bool hitEmitter = false;
        float3 hitColor = 0.0;
        float hitDistance = 0.0;
        float hitEmitterMask = 0.0;
        for (int step = 1; step <= iRaySteps; step++) {
            rayPos += rayStep;
            if (rayPos.x < 0.0 || rayPos.x > 1.0 || rayPos.y < 0.0 || rayPos.y > 1.0) break;
            float sceneZ = GetSmoothDepth(rayPos.xy);
            if (rayPos.z > sceneZ && rayPos.z < sceneZ + 0.05) {
                hitGeo = true;
                hitDistance = float(step);
                
                float3 potentialLight = tex2Dlod(sColorMips, float4(rayPos.xy, 0.0, 0.0)).rgb;
                float hitLuma = getLuminance(potentialLight);
                hitEmitterMask = smoothstep(max(0.0, fEmitterThreshold - fEmitterSoftness), min(1.0, fEmitterThreshold + fEmitterSoftness), hitLuma);
                if (hitEmitterMask > 0.001) {
                    hitColor = potentialLight;
                    hitEmitter = true;
                }
                break;
            }
        }

        if (hitGeo) {
            float occlusionBias = smoothstep(1.5, 4.0, hitDistance);
            float aoWeight = 1.0 - (hitDistance / float(iRaySteps));
            totalAO += saturate(aoWeight) * occlusionBias;
            if (hitEmitter) {
                float physicalDist = hitDistance * fRayStepSize;
                float energyFalloff = 1.0 / ((physicalDist * physicalDist * 0.05) + 1.0);
                float bounceWrap = saturate(dot(normal, normalize(rayDir3D)));
                totalBounceColor += ToLinear(hitColor) * bounceWrap * energyFalloff * hitEmitterMask;
                validHits += 1.0;
            }
        }
    }

    if (validHits > 0.0) {
        totalBounceColor = (totalBounceColor / validHits) * fBounceMultiplier;
        float bounceLuma = getLuminance(totalBounceColor);
        totalBounceColor = max(0.0, lerp(float3(bounceLuma, bounceLuma, bounceLuma), totalBounceColor, fBounceSaturation));
    }
    
    float waveAO = 1.0 - (totalAO / float(samples));
    return float4(ToGamma(totalBounceColor), waveAO);
}

// PASS 3: DOWNSAMPLE
float4 PSBounceDownsample(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target {
    float2 px = float2(1.0 / BUFFER_WIDTH, 1.0 / BUFFER_HEIGHT) * max(1.0, fDenoiserSpread);
    float4 G = tex2D(sGIHits, uv);
    float4 A = tex2D(sGIHits, uv + float2(-2.0, -2.0) * px);
    float4 C = tex2D(sGIHits, uv + float2( 2.0, -2.0) * px);
    float4 K = tex2D(sGIHits, uv + float2(-2.0,  2.0) * px);
    float4 M = tex2D(sGIHits, uv + float2( 2.0,  2.0) * px);
    float4 B = tex2D(sGIHits, uv + float2( 0.0, -2.0) * px);
    float4 F = tex2D(sGIHits, uv + float2(-2.0,  0.0) * px);
    float4 H = tex2D(sGIHits, uv + float2( 2.0,  0.0) * px);
    float4 L = tex2D(sGIHits, uv + float2( 0.0,  2.0) * px);
    float4 D = tex2D(sGIHits, uv + float2(-1.0, -1.0) * px);
    float4 E = tex2D(sGIHits, uv + float2( 1.0, -1.0) * px);
    float4 I = tex2D(sGIHits, uv + float2(-1.0,  1.0) * px);
    float4 J = tex2D(sGIHits, uv + float2( 1.0,  1.0) * px);
    return G * 0.125 + (A + C + K + M) * 0.03125 + (B + F + H + L) * 0.0625 + (D + E + I + J) * 0.125;
}

// PASS 4: UPSAMPLE
float4 PSBounceUpsample(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target {
    float2 px = float2(1.0 / (BUFFER_WIDTH / 4.0), 1.0 / (BUFFER_HEIGHT / 4.0)) * max(1.0, fDenoiserSpread);
    float4 up = tex2D(sBounceDown, uv + float2(-1.0, -1.0) * px) * 1.0 + tex2D(sBounceDown, uv + float2( 0.0, -1.0) * px) * 2.0 + tex2D(sBounceDown, uv + float2( 1.0, -1.0) * px) * 1.0;
    up += tex2D(sBounceDown, uv + float2(-1.0,  0.0) * px) * 2.0 + tex2D(sBounceDown, uv + float2( 0.0,  0.0) * px) * 4.0 + tex2D(sBounceDown, uv + float2( 1.0,  0.0) * px) * 2.0;
    up += tex2D(sBounceDown, uv + float2(-1.0,  1.0) * px) * 1.0 + tex2D(sBounceDown, uv + float2( 0.0,  1.0) * px) * 2.0 + tex2D(sBounceDown, uv + float2( 1.0,  1.0) * px) * 1.0;
    return up / 16.0;
}

// PASS 5: COMPOSITE (MASTERING STAGE)
float4 PSMainRender(float4 pos : SV_Position, float2 texcoord : TexCoord) : SV_Target {
    float2 uv = texcoord;
    float3 baseColor = tex2D(sColorMips, uv).rgb;
    float baseLuma = getLuminance(baseColor);
    
    // Evaluate current depth for the GI fade mask
    float currentZ = GetSmoothDepth(uv);
    float giFadeMask = 1.0 - smoothstep(fDepthFadeStart, max(fDepthFadeStart + 0.001, fDepthFadeEnd), currentZ);
    
    float4 giData = tex2D(sBounceUp, uv); 
    float3 pureBounce = giData.rgb;
    float waveAO = giData.a; 
    
    if (bEnableWaveAO) {
        waveAO = lerp(1.0, waveAO, fWaveAOStrength * giFadeMask);
        baseColor *= waveAO;
    }

    if (u_debug_mode == 1) return tex2D(sGIHits, uv);
    if (u_debug_mode == 2) return float4(pureBounce, 1.0); 
    if (u_debug_mode == 3) return float4(waveAO, waveAO, waveAO, 1.0);
    if (bPureLightReprojection) return float4(pureBounce * waveAO, 1.0);

    float3 physicallyBouncedLight = pureBounce * baseColor;
    float occlusionMask = smoothstep(1.0, 0.0, baseLuma);
    
    // Radiosity Bloom Softening (De-concentrates hotspots)
    float pureLuma = getLuminance(pureBounce);
    float bloomFadeMask = smoothstep(0.0, max(0.001, fBloomSoftness), pureLuma);
    float3 airGlow = pureBounce * bloomFadeMask * fRadiosityBloom;
    
    // Apply the fade mask so the GI doesn't draw over broken deep space/skyboxes
    float3 giColor = ((physicallyBouncedLight * occlusionMask) + airGlow) * giFadeMask;
    float3 finalColor = baseColor;
    
    // GI Blend Modes
    if (iGIBlendMode == 0) finalColor = baseColor + giColor; // Physical Additive
    else if (iGIBlendMode == 1) finalColor = 1.0 - (1.0 - saturate(baseColor)) * (1.0 - saturate(giColor)); // Screen
    else if (iGIBlendMode == 2) finalColor = max(baseColor, giColor); // Lighten

    return float4(finalColor, 1.0);
}

technique MPR_Harmonic_SSGI {
    pass CopyScene { VertexShader = PostProcessVS; PixelShader = PSCopyToMips; RenderTarget = texColorMips; }
    pass HarmonicScan { VertexShader = PostProcessVS; PixelShader = PSHarmonicScan; RenderTarget = texGIHits; }
    pass BounceDownsample { VertexShader = PostProcessVS; PixelShader = PSBounceDownsample; RenderTarget = texBounceDown; }
    pass BounceUpsample { VertexShader = PostProcessVS; PixelShader = PSBounceUpsample; RenderTarget = texBounceUp; }
    pass MainRender { VertexShader = PostProcessVS; PixelShader = PSMainRender; }
}