/**
 * =============================================================================
 * MPR Harmonic Remaster Engine
 * =============================================================================
 * A high-efficiency Screen Space Global Illumination engine.
 * Designed to remaster older games by calculating game light as real light physics.
 * Optimized for DirectX 9 / 10 / OpenGL (Shader Model 3.0 compliance).
 * * Copyright (c) 2026 Wrench & Must Play Reviews. All rights reserved.
 * * LICENSE: MIT License
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 * * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 * * DISCLAIMER OF LIABILITY:
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 * * OPEN SOURCE ATTRIBUTIONS:
 * - Interleaved Gradient Noise (IGN) by Jorge Jimenez (Activision Blizzard)
 * - Standard library dependencies via ReShade.fxh (crosire)
 * =============================================================================
 */

#include "ReShade.fxh"

// ------------------------------------------------------------------------------------------------
// 1. TEXTURES & SAMPLERS
// ------------------------------------------------------------------------------------------------

texture texColorMips { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
sampler sColorMips { Texture = texColorMips; AddressU = CLAMP; AddressV = CLAMP; MagFilter = LINEAR; MinFilter = LINEAR; };

texture texLidarPass { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
sampler sLidarPass { Texture = texLidarPass; AddressU = CLAMP; AddressV = CLAMP; MagFilter = LINEAR; MinFilter = LINEAR; };

texture texBounceDown { Width = BUFFER_WIDTH / 4; Height = BUFFER_HEIGHT / 4; Format = RGBA16F; };
sampler sBounceDown { Texture = texBounceDown; AddressU = CLAMP; AddressV = CLAMP; MagFilter = LINEAR; MinFilter = LINEAR; };

texture texBounceUp { Width = BUFFER_WIDTH / 2; Height = BUFFER_HEIGHT / 2; Format = RGBA16F; };
sampler sBounceUp { Texture = texBounceUp; AddressU = CLAMP; AddressV = CLAMP; MagFilter = LINEAR; MinFilter = LINEAR; };

// --- STATIC ARRAY: Dither offsets for soft light wrapping ---
static const float2 DITHER_OFFSETS[16] = { 
    float2(-0.375, -0.375), float2(0.125, -0.375), float2(-0.125, -0.125), float2(0.375, -0.125),
    float2(-0.375,  0.125), float2(0.125,  0.125), float2(-0.125,  0.375), float2(0.375,  0.375),
    float2(-0.125, -0.375), float2(0.375, -0.375), float2(-0.375, -0.125), float2(0.125, -0.125),
    float2(-0.125,  0.125), float2(0.375,  0.125), float2(-0.375,  0.375), float2(0.125,  0.375)
};

// ------------------------------------------------------------------------------------------------
// 2. UI: GLOBAL SWITCHES
// ------------------------------------------------------------------------------------------------

uniform int u_debug_mode <
    ui_category = "1. Global Switches";
    ui_type = "combo";
    ui_label = "Debug View";
    ui_items = "Final Image\0De-Lit Scene (Albedo)\0Combined Normals\0Deferred Harmonic Light Buffer\0Harmonic B: Atmosphere\0Combined AO Map (Depth + Tex)\0Texture Specular\0Dual-Pass Bounce Buffer\0";
> = 0;

uniform bool bPureLightReprojection < ui_category = "1. Global Switches"; ui_label = "Mode: Pure Light Reprojection"; > = false;

uniform int iLightSuperRes < 
    ui_category = "1. Global Switches";
    ui_type = "combo";
    ui_label = "Harmonic Soft Wrap Quality";
    ui_items = "1x (Sharp/Fast)\0 4x (Low-Res)\0 8x (High-Res)\0 16x (Extreme)\0";
> = 2;

uniform float fInputGamma < ui_category = "1. Global Switches"; ui_label = "Input Signal Gamma"; ui_type = "slider"; ui_min = 1.0; ui_max = 3.0; > = 2.2;

uniform bool bEnableSurfaceLidar < ui_label = "Enable Primary Harmonic Scanner"; ui_category = "1. Global Switches"; > = true;
uniform bool bEnableAirLidar < ui_label = "Enable Atmospheric Fog"; ui_category = "1. Global Switches"; > = true;
uniform bool bEnableTextureGen < ui_label = "Enable Ambient Occlusion & Texture Gen"; ui_category = "1. Global Switches"; > = true;
uniform bool bEnableEmissiveWrap < ui_label = "Enable Surface Emissive Wrap"; ui_category = "1. Global Switches"; > = true;
uniform bool bEnableToneRepair < ui_label = "Enable Tone Repair"; ui_category = "1. Global Switches"; > = true;

// ------------------------------------------------------------------------------------------------
// UI: DOOM DEPTH ENGINE
// ------------------------------------------------------------------------------------------------

uniform bool bUseDepthBuffer < ui_category = "2. Doom Depth Engine"; ui_label = "Use Depth Buffer (Master Switch)"; > = false; 
uniform bool bForceDoomLayers < ui_category = "2. Doom Depth Engine"; ui_label = "Force Fake Depth (Luma Based)"; > = true; 
uniform bool bInvertFakeDepth < ui_category = "2. Doom Depth Engine"; ui_label = "Invert Fake Depth (Dark = Near)"; > = false; 
uniform float fFakeDepthScale < ui_category = "2. Doom Depth Engine"; ui_type = "slider"; ui_label = "Fake Depth Reach"; ui_min = 0.1; ui_max = 5.0; > = 1.0;
uniform float fDepthMultiplier < ui_category = "2. Doom Depth Engine"; ui_type = "drag"; ui_label = "Real Depth Scale"; ui_min = 0.01; ui_max = 10.0; > = 1.0;
uniform float fDepthCompression < ui_category = "2. Doom Depth Engine"; ui_type = "slider"; ui_label = "Depth Range Squash"; ui_min = 0.001; ui_max = 1.0; > = 1.0;
uniform bool bFlipDepth < ui_category = "2. Doom Depth Engine"; ui_label = "Invert Z-Buffer"; > = true;

// ------------------------------------------------------------------------------------------------
// UI: ALBEDO RECONSTRUCTION
// ------------------------------------------------------------------------------------------------

uniform bool bEnableAlbedoFlat < ui_category = "3. Albedo Reconstruction"; ui_label = "Enable Albedo Flattening"; > = false; 
uniform float fAlbedoFlattenStr < ui_category = "3. Albedo Reconstruction"; ui_type = "slider"; ui_label = "Standard Flattening"; ui_min = 0.0; ui_max = 1.0; > = 0.0;

// ------------------------------------------------------------------------------------------------
// UI: AMBIENT OCCLUSION & TEXTURE GEN
// ------------------------------------------------------------------------------------------------

uniform bool bEnableDepthAO < ui_category = "4. Ambient Occlusion & Texture Gen"; ui_label = "Enable Depth SSAO (DDSAO)"; > = true;
uniform float fDepthAOStrength < ui_category = "4. Ambient Occlusion & Texture Gen"; ui_type = "slider"; ui_label = "Depth SSAO Strength"; ui_min = 0.0; ui_max = 5.0; > = 2.0;
uniform float fDepthAORadius < ui_category = "4. Ambient Occlusion & Texture Gen"; ui_type = "slider"; ui_label = "Depth SSAO Radius"; ui_min = 1.0; ui_max = 30.0; > = 10.0;

uniform float fTextureAOStrength < ui_category = "4. Ambient Occlusion & Texture Gen"; ui_type = "slider"; ui_label = "Texture AO Strength (Fallback)"; ui_min = 0.0; ui_max = 2.0; > = 0.4;
uniform float fSpecularLumaStart < ui_category = "4. Ambient Occlusion & Texture Gen"; ui_type = "slider"; ui_label = "Specular Luma Threshold"; ui_min = 0.0; ui_max = 1.0; > = 0.035;
uniform float fSpecularSmoothness < ui_category = "4. Ambient Occlusion & Texture Gen"; ui_type = "slider"; ui_label = "Specular Roll-off"; ui_min = 0.001; ui_max = 1.0; > = 0.2;
uniform float fSpecularIntensityGen < ui_category = "4. Ambient Occlusion & Texture Gen"; ui_type = "slider"; ui_label = "Generated Specular Power"; ui_min = 0.0; ui_max = 3.0; > = 1.0;

// ------------------------------------------------------------------------------------------------
// UI: GEOMETRY & SURFACE DETAIL
// ------------------------------------------------------------------------------------------------

uniform bool bShowSurfaceDetails < ui_category = "5. Geometry & Normals"; ui_label = "Show Surface Details (Visual)"; > = true; 
uniform bool bNormalUseDepth < ui_category = "5. Geometry & Normals"; ui_label = "Use Depth for Normals"; > = true;
uniform float fNormalSpread < ui_category = "5. Geometry & Normals"; ui_type = "slider"; ui_label = "Normal Smoothness"; ui_min = 0.0; ui_max = 2.0; > = 0.5;
uniform float fLumaNormalStrength < ui_category = "5. Geometry & Normals"; ui_type = "slider"; ui_label = "Texture Normal Strength"; ui_min = 0.0; ui_max = 5.0; > = 0.343; 
uniform float fDepthNormalStrength < ui_category = "5. Geometry & Normals"; ui_type = "slider"; ui_label = "Depth Normal Strength"; ui_min = 0.0; ui_max = 5.0; > = 0.17;
uniform int iDetailBlend < ui_category = "5. Geometry & Normals"; ui_type = "combo"; ui_label = "Visual Detail Blend Mode"; ui_items = "Add (Linear)\0Screen (Safe)\0Max (Lighten Only)\0"; > = 0;
uniform float fSurfaceDetailStrength < ui_category = "5. Geometry & Normals"; ui_type = "slider"; ui_label = "Visual Detail Intensity"; ui_min = 0.0; ui_max = 2.0; > = 0.71; 

// ------------------------------------------------------------------------------------------------
// UI: PRIMARY SURFACE WRAP
// ------------------------------------------------------------------------------------------------

uniform float fLightSourceLux < ui_category = "6a. Harmonic Primary Wrap"; ui_type = "slider"; ui_label = "Primary Light Intensity (Lux)"; ui_min = 0.0; ui_max = 1000.0; > = 314.16;
uniform float fPenumbraSoftness < ui_category = "6a. Harmonic Primary Wrap"; ui_type = "slider"; ui_label = "Wrap Softness"; ui_min = 0.01; ui_max = 1.0; > = 1.0; 

uniform int iPrimaryBlend < ui_category = "6a. Harmonic Primary Wrap"; ui_type = "combo"; ui_label = "Light Blend Mode"; ui_items = "Add (Bright / May Blowout)\0Screen (Safe / No Blowout)\0Max (Lighten Only)\0"; > = 1;
uniform int iShadowBlend < ui_category = "6a. Harmonic Primary Wrap"; ui_type = "combo"; ui_label = "Shadow Blend Mode"; ui_items = "Multiply (Standard)\0Subtract (Harsh/Deep)\0"; > = 0;

uniform float fShadowWrapPower < ui_category = "6a. Harmonic Primary Wrap"; ui_type = "slider"; ui_label = "Wrap Shadow Intensity"; ui_min = 0.0; ui_max = 5.0; > = 1.0;
uniform float fShadowWrapSpread < ui_category = "6a. Harmonic Primary Wrap"; ui_type = "slider"; ui_label = "Wrap Spread"; ui_min = 0.01; ui_max = 1.0; > = 1.0; 
uniform float fSurfaceLidarCutoff < ui_category = "6a. Harmonic Primary Wrap"; ui_type = "slider"; ui_label = "Light Cutoff Threshold"; ui_min = 0.0; ui_max = 1.0; > = 0.0;
uniform float fLidarScatterRadius < ui_category = "6a. Harmonic Primary Wrap"; ui_type = "slider"; ui_label = "Soft Wrap Scatter Radius (Pixels)"; ui_min = 1.0; ui_max = 30.0; > = 5.0;

// ------------------------------------------------------------------------------------------------
// UI: SECONDARY TERMINATOR FILL
// ------------------------------------------------------------------------------------------------

uniform bool bEnableSecondaryFill < ui_category = "6b. Harmonic Terminator Fill"; ui_label = "Enable Terminator Fill Light"; > = true;
uniform float fSecondaryLux < ui_category = "6b. Harmonic Terminator Fill"; ui_type = "slider"; ui_label = "Fill Light Intensity (Lux)"; ui_min = 0.0; ui_max = 500.0; > = 45.0;
uniform float fSecondaryWrap < ui_category = "6b. Harmonic Terminator Fill"; ui_type = "slider"; ui_label = "Fill Edge Depth"; ui_min = 0.1; ui_max = 5.0; > = 2.0;

// ------------------------------------------------------------------------------------------------
// UI: DUAL-PASS BOUNCE LIGHT
// ------------------------------------------------------------------------------------------------

uniform bool bEnableMultiBounce < ui_category = "7. Harmonic Bounce Radiosity"; ui_label = "Enable Bounce Calculation"; > = true;
uniform bool bUseSqrtBounceCurve < ui_category = "7. Harmonic Bounce Radiosity"; ui_label = "Use Sqrt Bounce Curve"; > = true;

uniform int iBounceStyle < 
    ui_category = "7. Harmonic Bounce Radiosity"; 
    ui_type = "combo"; 
    ui_label = "Bounce Style (Algorithm)"; 
    ui_items = "Modern Soft Radiosity (Liquid/Terminator Mask)\0Classic Punchy Bounce (Sharp/Direct)\0"; 
> = 0;

uniform int iBounceBlend < ui_category = "7. Harmonic Bounce Radiosity"; ui_type = "combo"; ui_label = "Bounce Compositing"; ui_items = "Screen (Safe / No Clipping)\0Add (Bright / Prone to Clipping)\0"; > = 0;
uniform float fLidarSpread < ui_category = "7. Harmonic Bounce Radiosity"; ui_type = "slider"; ui_label = "Dual-Filter Spread"; ui_min = 0.0; ui_max = 10.0; > = 2.0;
uniform float fBounceFlux < ui_category = "7. Harmonic Bounce Radiosity"; ui_type = "slider"; ui_label = "Bounce Flux (Glow)"; ui_min = 0.0; ui_max = 5.0; > = 1.0;
uniform float fSurfaceLightThreshold < ui_category = "7. Harmonic Bounce Radiosity"; ui_type = "slider"; ui_label = "Bounce Threshold"; ui_min = 0.0; ui_max = 1.0; > = 0.3;

// ------------------------------------------------------------------------------------------------
// UI: ATMOSPHERE PHYSICS
// ------------------------------------------------------------------------------------------------

uniform int iFogBlend < ui_category = "8. Atmosphere Physics"; ui_type = "combo"; ui_label = "Fog Blend Mode (Fix Clipping)"; ui_items = "Screen (Safe / No Clipping)\0Add (Bright / Prone to Clipping)\0"; > = 0;
uniform bool bAtmosphereVolumetric < ui_category = "8. Atmosphere Physics"; ui_label = "Use Volumetric Depth"; > = true;
uniform float fFogVolumeOpacity < ui_category = "8. Atmosphere Physics"; ui_type = "slider"; ui_label = "Fog Volume Opacity (Thickness)"; ui_min = 0.0; ui_max = 5.0; > = 1.0;
uniform float fDepthFadeStart < ui_category = "8. Atmosphere Physics"; ui_type = "slider"; ui_label = "Fog Start (Near)"; ui_min = 0.0; ui_max = 1.0; > = 0.0;
uniform float fDepthFadeEnd < ui_category = "8. Atmosphere Physics"; ui_type = "slider"; ui_label = "Fog End (Far)"; ui_min = 0.0; ui_max = 1.0; > = 1.0;
uniform float fFogLightReactivity < ui_category = "8. Atmosphere Physics"; ui_type = "slider"; ui_label = "Fog Light Glow Intensity"; ui_min = 0.0; ui_max = 5.0; > = 1.0;
uniform float fAtmosphereHumidity < ui_category = "8. Atmosphere Physics"; ui_type = "slider"; ui_label = "Air Humidity (Mie)"; ui_min = 0.0; ui_max = 1.0; > = 0.2;
uniform float fAtmosphereDensity < ui_category = "8. Atmosphere Physics"; ui_type = "slider"; ui_label = "Air Density (Rayleigh)"; ui_min = 0.0; ui_max = 2.0; > = 1.0;
uniform bool bEnableSpectralRecolor < ui_category = "8. Atmosphere Physics"; ui_label = "Enable Spectral Recolor"; > = true;
uniform float fScatterDensity < ui_category = "8. Atmosphere Physics"; ui_type = "slider"; ui_label = "Scatter Density"; ui_min = 0.0; ui_max = 1.0; > = 0.5;
uniform bool bEnablePrism < ui_category = "8. Atmosphere Physics"; ui_label = "Enable Fog Prism (Chromatic)"; > = false;
uniform float fPrismSeparation < ui_category = "8. Atmosphere Physics"; ui_type = "slider"; ui_label = "Prism Separation"; ui_min = 0.0; ui_max = 5.0; > = 1.0;

// ------------------------------------------------------------------------------------------------
// UI: EMISSIVE WRAP 
// ------------------------------------------------------------------------------------------------

uniform float fEmissiveThreshold < ui_category = "9. Emissive Wrap"; ui_type = "slider"; ui_label = "Emissive Threshold"; ui_min = 0.0; ui_max = 1.0; > = 0.1;
uniform float fEmissiveGain < ui_category = "9. Emissive Wrap"; ui_type = "slider"; ui_label = "Emissive Boost"; ui_min = 0.0; ui_max = 5.0; > = 0.475;

// ------------------------------------------------------------------------------------------------
// UI: MASTERING & TONE REPAIR
// ------------------------------------------------------------------------------------------------

uniform bool bShowClipping < ui_category = "10. Mastering"; ui_label = "DEBUG: Highlight Clipping Test"; > = false;

uniform bool bEnableToneRepairPre < ui_category = "11. Tone Repair"; ui_label = "Enable Pre-Repair (Fix Input)"; > = true;
uniform float fTargetNitsPre < ui_category = "11. Tone Repair"; ui_type = "slider"; ui_label = "Input Target Nits"; ui_step = 10.0; ui_min = 10.0; ui_max = 1000.0; > = 100.0;
uniform bool bEnableToneRepairPost < ui_category = "11. Tone Repair"; ui_label = "Enable Post-Repair (Master Output)"; > = true;
uniform float fTargetNitsPost < ui_category = "11. Tone Repair"; ui_type = "slider"; ui_label = "Output Peak Nits"; ui_step = 10.0; ui_min = 100.0; ui_max = 4000.0; > = 200.0; 

// =============================================================================
// 3. HELPER FUNCTIONS
// =============================================================================

float getLuminance(float3 rgb) { return dot(rgb, float3(0.2126, 0.7152, 0.0722)); }
float3 ToLinear(float3 sRGB) { return pow(max(sRGB, 0.0), fInputGamma); }
float3 ToGamma(float3 linearRGB) { return pow(max(linearRGB, 0.0), 1.0 / fInputGamma); }

float3 GetDeShadedAlbedo(float3 color, float luma) {
    if (!bEnableAlbedoFlat) return color;
    float3 flatColor = color / max(luma, 0.01);
    float totalFlatten = saturate(fAlbedoFlattenStr);
    if (totalFlatten > 0.0) return lerp(color, flatColor * 0.5, totalFlatten);
    return color;
}

float3 ApplyToneRepair(float3 color, float nits) {
    float maxWhite = nits / 100.0;
    float luma = getLuminance(color);
    float compressedLuma = luma * (1.0 + (luma / (maxWhite * maxWhite))) / (1.0 + luma);
    float ratio = compressedLuma / max(luma, 0.0001);
    return color * ratio;
}

float3 BlendLight(float3 base, float3 blend, int mode) {
    if (mode == 0) return base + blend; 
    if (mode == 1) return 1.0 - (1.0 - saturate(base)) * (1.0 - saturate(blend)); 
    if (mode == 2) return max(base, blend); 
    return base + blend;
}

float3 BlendShadow(float3 base, float shadowStr, int mode) {
    if (mode == 0) return base * (1.0 - saturate(shadowStr)); 
    if (mode == 1) return max(0.0, base - shadowStr); 
    return base * (1.0 - saturate(shadowStr));
}

float GetPhysicalWrap(float3 normal, float3 viewDir, float softness) {
    float NdotV = dot(normal, viewDir);
    float wrap = (NdotV * 0.5) + 0.5;
    return smoothstep(0.5 - softness, 0.5 + softness, wrap);
}

// --- FIX: Adaptive Fake Depth ---
float GetSmoothDepth(float2 uv) {
    if (bUseDepthBuffer) {
        float d = ReShade::GetLinearizedDepth(uv);
        if (bFlipDepth) d = 1.0 - d;
        return pow(max(0.0001, d), fDepthCompression) * fDepthMultiplier;
    }
    if (bForceDoomLayers) {
        float luma = getLuminance(tex2Dlod(sColorMips, float4(uv, 0.0, 0.0)).rgb);
        if (bInvertFakeDepth) luma = 1.0 - saturate(luma);
        return saturate(luma * fFakeDepthScale);
    }
    return 1.0;
}

// --- FIX: Jimenez Smooth SSAO adapted for Fake Depth ---
float GetSmoothSSAO(float2 uv, float centerDepth) {
    // Removed the lockout that killed SSAO when real depth was disabled
    if (!bUseDepthBuffer && !bForceDoomLayers) return 1.0;
    
    float ao = 0.0;
    float2 px = float2(1.0 / BUFFER_WIDTH, 1.0 / BUFFER_HEIGHT) * fDepthAORadius;
    
    // Jimenez Interleaved Gradient Noise (IGN)
    float2 screenPos = uv * float2(BUFFER_WIDTH, BUFFER_HEIGHT);
    float noise = frac(52.9829189 * frac(dot(screenPos, float2(0.06711056, 0.00583715))));
    
    float theta = noise * 6.2831853; // 2 * PI
    float c = cos(theta);
    float s = sin(theta);
    
    int samples = 8; 
    
    for (int i = 0; i < samples; i++) {
        float r = sqrt((float(i) + 0.5) / float(samples));
        float angle = float(i) * 2.3999632; 
        
        float2 offset = float2(cos(angle), sin(angle)) * r;
        
        float2 rotatedOffset = float2(offset.x * c - offset.y * s, offset.x * s + offset.y * c);
        rotatedOffset *= px;
        
        float sampleDepth = GetSmoothDepth(uv + rotatedOffset);
        float depthDelta = centerDepth - sampleDepth;
        
        // Relax the range check and intensity if using noisy Luma Depth
        float rangeLimit = bUseDepthBuffer ? 0.005 : 0.2;
        float rangeCheck = smoothstep(0.0, 1.0, rangeLimit / (abs(depthDelta) + 0.0001));
        
        if (depthDelta > 0.0001) {
            float intensityMult = bUseDepthBuffer ? 1000.0 : 15.0; // Stop Luma from deep-frying
            ao += clamp(depthDelta * intensityMult, 0.0, 1.0) * rangeCheck; 
        }
    }
    
    return 1.0 - saturate((ao / float(samples)) * fDepthAOStrength * 2.0);
}

float3 GetNormalMap(float2 uv, float spread, float specWeight) {
    float2 px = float2(1.0 / BUFFER_WIDTH, 1.0 / BUFFER_HEIGHT); 
    
    float3 t = tex2Dlod(sColorMips, float4(uv + float2(0, -px.y), 0.0, 0.0)).rgb;
    float3 b = tex2Dlod(sColorMips, float4(uv + float2(0, px.y), 0.0, 0.0)).rgb;
    float3 l = tex2Dlod(sColorMips, float4(uv + float2(-px.x, 0), 0.0, 0.0)).rgb;
    float3 r = tex2Dlod(sColorMips, float4(uv + float2(px.x, 0), 0.0, 0.0)).rgb;

    float dynamicStrength = fLumaNormalStrength + (specWeight * 2.0);

    float dX_L = (getLuminance(r) - getLuminance(l)) * dynamicStrength;
    float dY_L = (getLuminance(b) - getLuminance(t)) * dynamicStrength;

    float dX_D = 0.0; float dY_D = 0.0;
    if (bNormalUseDepth) {
        float d_t = GetSmoothDepth(uv + float2(0, -px.y));
        float d_b = GetSmoothDepth(uv + float2(0, px.y));
        float d_l = GetSmoothDepth(uv + float2(-px.x, 0));
        float d_r = GetSmoothDepth(uv + float2(px.x, 0));
        dX_D = (d_r - d_l) * fDepthNormalStrength * 10.0;
        dY_D = (d_b - d_t) * fDepthNormalStrength * 10.0;
    }
    return normalize(float3(dX_L + dX_D, dY_L + dY_D, 1.0));
}

float3 GetComplexAtmosphere(float3 mainLight, float3 fogLight, float depth, float humidity, float density, float reactivity) {
    float3 rayleighBlue = float3(0.1, 0.2, 0.4);
    float3 rayleighRed = float3(0.8, 0.4, 0.1);

    float densityCurve = smoothstep(0.0, 1.0, depth * density);
    float3 clearAirPhysics = lerp(rayleighBlue * 0.5, rayleighRed, densityCurve);
    float3 mieScatter = fogLight * reactivity; 

    float3 absorption = mainLight * (1.0 - (depth * density * 0.3));
    float3 finalAtmosphere = lerp(clearAirPhysics * absorption, mieScatter, humidity);
    return lerp(mainLight, finalAtmosphere, density * 0.5);
}

// =============================================================================
// 4. SHADERS (DEFERRED PIPELINE)
// =============================================================================

// PASS 1: G-BUFFER COPY
float4 PSCopyToMips(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target { return tex2D(ReShade::BackBuffer, uv); }

// PASS 2: CALCULATE DIRECT LIGHT & SOFT WRAP
float4 PSLidarDirect(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target {
    if (!bEnableSurfaceLidar) return float4(0.0, 0.0, 0.0, 0.0);

    float2 px = float2(1.0 / BUFFER_WIDTH, 1.0 / BUFFER_HEIGHT);
    
    // FETCH LOCAL COLOR
    float3 localColor = tex2Dlod(sColorMips, float4(uv, 0.0, 0.0)).rgb;
    float baseLuma = getLuminance(localColor);
    float3 localLinear = ToLinear(localColor);
    
    float thresholdMask = smoothstep(fSurfaceLidarCutoff, fSurfaceLidarCutoff + 0.2, baseLuma);
    float texSpec = smoothstep(fSpecularLumaStart, fSpecularLumaStart + fSpecularSmoothness, baseLuma) * fSpecularIntensityGen;
    
    float dynSoftness = fPenumbraSoftness; 
    
    float3 viewDir = float3(0.0, 0.0, 1.0);
    float primaryLuxMult = fLightSourceLux / 314.1590;
    float secondaryLuxMult = fSecondaryLux / 314.1590;

    int samples = 1;
    if (iLightSuperRes == 1) samples = 4;
    else if (iLightSuperRes == 2) samples = 8;
    else if (iLightSuperRes == 3) samples = 16;
    
    float3 totalDirectLight = 0.0;
    float totalShadowSignal = 0.0;

    for (int i = 0; i < samples; i++) {
        float2 rayOffset = float2(0.0, 0.0);
        if (samples > 1) rayOffset = DITHER_OFFSETS[i] * px * fLidarScatterRadius; 
        
        float3 subNormal = GetNormalMap(uv + rayOffset, fNormalSpread, texSpec);
            
        float primaryWrap = GetPhysicalWrap(subNormal, viewDir, dynSoftness);
        float3 primaryDirect = localLinear * primaryLuxMult * primaryWrap;

        float3 secondaryDirect = 0.0;
        if (bEnableSecondaryFill) {
            float NdotV = saturate(dot(subNormal, viewDir));
            float edgeMask = pow(abs(1.0 - NdotV), fSecondaryWrap);
            secondaryDirect = localLinear * secondaryLuxMult * edgeMask;
        }

        float3 subDirectLight = primaryDirect + secondaryDirect;
        subDirectLight = ToGamma(subDirectLight * thresholdMask);
            
        float subShadowSignal = saturate((1.0 - GetPhysicalWrap(subNormal, viewDir, fShadowWrapSpread)) * fShadowWrapPower);

        totalDirectLight += subDirectLight;
        totalShadowSignal += subShadowSignal;
    }

    return float4(totalDirectLight / float(samples), totalShadowSignal / float(samples));
}

// PASS 3: DOWNSAMPLE PURE LIGHT
float4 PSBounceDownsample(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target {
    float curSpread = (iBounceStyle == 1) ? max(1.0, fLidarSpread * 0.5) : max(1.0, fLidarSpread);
    float2 px = float2(1.0 / BUFFER_WIDTH, 1.0 / BUFFER_HEIGHT) * curSpread;
    float3 G = tex2D(sLidarPass, uv).rgb;
    float3 A = tex2D(sLidarPass, uv + float2(-2.0, -2.0) * px).rgb; float3 C = tex2D(sLidarPass, uv + float2( 2.0, -2.0) * px).rgb;
    float3 K = tex2D(sLidarPass, uv + float2(-2.0,  2.0) * px).rgb; float3 M = tex2D(sLidarPass, uv + float2( 2.0,  2.0) * px).rgb;
    float3 B = tex2D(sLidarPass, uv + float2( 0.0, -2.0) * px).rgb; float3 F = tex2D(sLidarPass, uv + float2(-2.0,  0.0) * px).rgb;
    float3 H = tex2D(sLidarPass, uv + float2( 2.0,  0.0) * px).rgb; float3 L = tex2D(sLidarPass, uv + float2( 0.0,  2.0) * px).rgb;
    float3 D = tex2D(sLidarPass, uv + float2(-1.0, -1.0) * px).rgb; float3 E = tex2D(sLidarPass, uv + float2( 1.0, -1.0) * px).rgb;
    float3 I = tex2D(sLidarPass, uv + float2(-1.0,  1.0) * px).rgb; float3 J = tex2D(sLidarPass, uv + float2( 1.0,  1.0) * px).rgb;

    float3 down = G * 0.125 + (A + C + K + M) * 0.03125 + (B + F + H + L) * 0.0625 + (D + E + I + J) * 0.125;
    return float4(down, 1.0);
}

// PASS 4: UPSAMPLE PURE LIGHT
float4 PSBounceUpsample(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target {
    float curSpread = (iBounceStyle == 1) ? max(1.0, fLidarSpread * 0.5) : max(1.0, fLidarSpread);
    float2 px = float2(1.0 / (BUFFER_WIDTH / 4.0), 1.0 / (BUFFER_HEIGHT / 4.0)) * curSpread;
    float3 up = tex2D(sBounceDown, uv + float2(-1.0, -1.0) * px).rgb * 1.0 + tex2D(sBounceDown, uv + float2( 0.0, -1.0) * px).rgb * 2.0 + tex2D(sBounceDown, uv + float2( 1.0, -1.0) * px).rgb * 1.0;
    up += tex2D(sBounceDown, uv + float2(-1.0,  0.0) * px).rgb * 2.0 + tex2D(sBounceDown, uv + float2( 0.0,  0.0) * px).rgb * 4.0 + tex2D(sBounceDown, uv + float2( 1.0,  0.0) * px).rgb * 2.0;
    up += tex2D(sBounceDown, uv + float2(-1.0,  1.0) * px).rgb * 1.0 + tex2D(sBounceDown, uv + float2( 0.0,  1.0) * px).rgb * 2.0 + tex2D(sBounceDown, uv + float2( 1.0,  1.0) * px).rgb * 1.0;
    return float4(up / 16.0, 1.0);
}

// PASS 5: MAIN RENDER
float4 PSHarmonicRemaster(float4 pos : SV_Position, float2 texcoord : TexCoord) : SV_Target {
    float2 uv = texcoord;
    
    float3 baseColor = tex2Dlod(sColorMips, float4(uv, 0.0, 0.0)).rgb;
    if (bEnableToneRepair && bEnableToneRepairPre) baseColor = ApplyToneRepair(baseColor, fTargetNitsPre);

    float baseLuma = getLuminance(baseColor);
    baseColor = GetDeShadedAlbedo(baseColor, baseLuma); 
    baseLuma = getLuminance(baseColor);
    
    float smoothDepth = GetSmoothDepth(uv);
    
    // --- AMBIENT OCCLUSION PASS ---
    float texAO = 1.0; float texSpec = 0.0;
    if (bEnableTextureGen) {
        float lumaAO = 1.0 - (smoothstep(0.0, 0.5, 1.0 - baseLuma) * fTextureAOStrength);
        float depthAO = bEnableDepthAO ? GetSmoothSSAO(uv, smoothDepth) : 1.0;
        
        texAO = min(lumaAO, depthAO); 
        texSpec = smoothstep(fSpecularLumaStart, fSpecularLumaStart + fSpecularSmoothness, baseLuma) * fSpecularIntensityGen;
    }

    float3 mixedNormal = GetNormalMap(uv, fNormalSpread, texSpec);

    float4 lidarData = tex2D(sLidarPass, uv);
    float3 surfaceLidar = lidarData.rgb;
    float shadowSignal = lidarData.a;
    
    float3 surfaceWrap = 0.0; float3 airLidar = 0.0;

    float3 lightSourceColor = tex2Dlod(sColorMips, float4(uv, 0.0, 0.0)).rgb;
    if (bEnableEmissiveWrap) {
        float wrapLuma = getLuminance(lightSourceColor);
        float isEmissive = smoothstep(max(fEmissiveThreshold, 0.1), 1.0, wrapLuma);
        surfaceWrap = lightSourceColor * isEmissive * fEmissiveGain;
    }

    float3 bounceSource = 0.0;
    float3 appliedBounce = 0.0;
    
    if (bEnableMultiBounce || bEnableAirLidar) {
        bounceSource = tex2D(sBounceUp, uv).rgb;
    }
    
    if (bEnableMultiBounce) {
        float3 rawBounce = bounceSource * smoothstep(fSurfaceLightThreshold, fSurfaceLightThreshold + 0.3, getLuminance(bounceSource)) * fBounceFlux;
        
        float bounceFresnelMask = 1.0;
        if (iBounceStyle == 0) {
            float NdotV_Bounce = saturate(dot(mixedNormal, float3(0.0, 0.0, 1.0)));
            bounceFresnelMask = bUseSqrtBounceCurve ? sqrt(max(0.0001, 1.0 - (NdotV_Bounce * NdotV_Bounce))) : (1.0 - NdotV_Bounce);
        }
        
        appliedBounce = rawBounce * bounceFresnelMask;
    }
    
    if (bEnableAirLidar) {
        float mask = bAtmosphereVolumetric ? smoothstep(fDepthFadeEnd, fDepthFadeStart, smoothDepth) : 0.5;
        
        float3 rawFogBloom = tex2Dlod(sColorMips, float4(uv, 0.0, 0.0)).rgb; 
        float3 fogLightBase = rawFogBloom * smoothstep(fSurfaceLightThreshold, fSurfaceLightThreshold + 0.3, getLuminance(rawFogBloom));
        float3 finalAir = GetComplexAtmosphere(float3(0.02, 0.02, 0.02) + fogLightBase, fogLightBase, smoothDepth, fAtmosphereHumidity, fAtmosphereDensity, fFogLightReactivity);

        if (bEnablePrism && bAtmosphereVolumetric) {
            float separation = fPrismSeparation * 0.02 * mask * smoothstep(0.0, 0.1, smoothDepth);
            finalAir.r *= smoothstep(fDepthFadeEnd, fDepthFadeStart, smoothDepth - separation);
            finalAir.g *= smoothstep(fDepthFadeEnd, fDepthFadeStart, smoothDepth);
            finalAir.b *= smoothstep(fDepthFadeEnd, fDepthFadeStart, smoothDepth + separation);
        } else finalAir *= mask;

        airLidar = finalAir * saturate(mask + (1.0 - fScatterDensity)) * fFogVolumeOpacity; 
    }

    baseColor *= texAO; 
    float3 litColor = baseColor;

    if (bPureLightReprojection) litColor = float3(0.0, 0.0, 0.0); 

    // DIRECT LIGHT COMPOSITING
    if (bEnableSurfaceLidar) {
        float3 shapedLidar = BlendShadow(surfaceLidar, shadowSignal, iShadowBlend);
        litColor = BlendLight(litColor, shapedLidar, iPrimaryBlend);
    }
    if (bEnableEmissiveWrap) litColor += surfaceWrap;
    
    if (bEnableMultiBounce) {
        if (iBounceBlend == 0) litColor = 1.0 - (1.0 - saturate(litColor)) * (1.0 - saturate(appliedBounce));
        else litColor += appliedBounce;
    }
    
    if (bEnableAirLidar) {
        if (iFogBlend == 0) litColor = 1.0 - (1.0 - saturate(litColor)) * (1.0 - saturate(airLidar));
        else litColor += airLidar;
    }

    if (bShowSurfaceDetails) {
        float bump = dot(mixedNormal, float3(0.707, 0.707, 0.0));
        float litLuma = getLuminance(litColor); 
        litColor = BlendLight(litColor, float3(bump, bump, bump) * smoothstep(0.0, 0.2, litLuma) * fSurfaceDetailStrength, iDetailBlend);
    }

    if (bEnableToneRepair && bEnableToneRepairPost) litColor = ApplyToneRepair(litColor, fTargetNitsPost);

    if (bShowClipping) {
        float peak = max(litColor.r, max(litColor.g, litColor.b));
        if (peak >= 0.99) return float4(1.0, 0.0, 0.0, 1.0);
        else if (peak >= 0.90) return float4(1.0, 0.0, 1.0, 1.0);
    }

    if (u_debug_mode == 1) return float4(baseColor, 1.0);
    if (u_debug_mode == 2) return float4(mixedNormal * 0.5 + 0.5, 1.0);
    if (u_debug_mode == 3) return float4(surfaceLidar, 1.0);
    if (u_debug_mode == 4) return float4(airLidar, 1.0);
    if (u_debug_mode == 5) return float4(texAO, texAO, texAO, 1.0); 
    if (u_debug_mode == 6) return float4(texSpec, texSpec, texSpec, 1.0);
    if (u_debug_mode == 7) return tex2D(sBounceUp, uv); 
    
    return float4(litColor, 1.0);
}

// =============================================================================
// 5. TECHNIQUE
// =============================================================================

technique MPR_Harmonic_Remaster_Engine < ui_label = "MPR Harmonic Remaster Engine"; >
{
    pass CopyScene { VertexShader = PostProcessVS; PixelShader = PSCopyToMips; RenderTarget = texColorMips; }
    pass LidarDirect { VertexShader = PostProcessVS; PixelShader = PSLidarDirect; RenderTarget = texLidarPass; }
    pass BounceDownsample { VertexShader = PostProcessVS; PixelShader = PSBounceDownsample; RenderTarget = texBounceDown; }
    pass BounceUpsample { VertexShader = PostProcessVS; PixelShader = PSBounceUpsample; RenderTarget = texBounceUp; }
    pass MainRender { VertexShader = PostProcessVS; PixelShader = PSHarmonicRemaster; }
}