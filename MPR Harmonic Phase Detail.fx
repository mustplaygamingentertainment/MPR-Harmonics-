/**
 * =============================================================================
 * MPR Harmonic Phase Detail - V2.1 (Grain-Free Deep Phase Edition)
 * =============================================================================
 * Copyright (c) 2026 Wrench & Must Play Reviews. All rights reserved.
 * * * ARCHITECTURE: 
 * Fuses 2.5D Topographical scanning with AMD-style Contrast Adaptive Sharpening 
 * (Phase Cancellation). Separates 3D geometric edges from 2D flat textures.
 * Fixed: Removed spatial jitter to eliminate static film grain artifacts.
 * * * LICENSE: MIT License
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
 * - Contrast Adaptive Sharpening (CAS) algorithm by AMD (FidelityFX)
 * - Standard library dependencies via ReShade.fxh (crosire)
 * =============================================================================
 */

#include "ReShade.fxh"

// ------------------------------------------------------------------------------------------------
// 1. UI SETTINGS
// ------------------------------------------------------------------------------------------------

uniform int u_debug_mode <
    ui_category = "1. Global Switches";
    ui_type = "combo";
    ui_label = "Debug View";
    ui_items = "Final Image\0Harmonic Detail Masks (Red=AA, Blue=Sharpen)\0";
> = 0;

uniform float fHarmonicAA < ui_category = "2. Smart Detail Engine"; ui_type = "slider"; ui_label = "3D Edge Smoothing (Phase AA)"; ui_min = 0.0; ui_max = 1.0; > = 0.5;
uniform float fHarmonicSharpen < ui_category = "2. Smart Detail Engine"; ui_type = "slider"; ui_label = "2D Texture Sharpening (CAS)"; ui_min = 0.0; ui_max = 1.0; > = 0.5;
uniform float fEdgeDepthThreshold < ui_category = "2. Smart Detail Engine"; ui_type = "slider"; ui_label = "3D Edge Detection Sensitivity"; ui_min = 0.0001; ui_max = 0.05; > = 0.002;
uniform float fTextureLumaThreshold < ui_category = "2. Smart Detail Engine"; ui_type = "slider"; ui_label = "2D Texture Detection Sensitivity"; ui_min = 0.01; ui_max = 0.5; > = 0.05;

// Depth Engine
uniform bool bUseDepthBuffer < ui_category = "3. Doom Depth Engine"; ui_label = "Use Depth Buffer (Master Switch)"; > = true; 
uniform bool bForceDoomLayers < ui_category = "3. Doom Depth Engine"; ui_label = "Force Fake Depth (Luma Based)"; > = false; 
uniform float fFakeDepthScale < ui_category = "3. Doom Depth Engine"; ui_type = "slider"; ui_label = "Fake Depth Reach"; ui_min = 0.1; ui_max = 5.0; > = 1.0;
uniform float fDepthMultiplier < ui_category = "3. Doom Depth Engine"; ui_type = "drag"; ui_label = "Real Depth Scale"; ui_min = 0.01; ui_max = 10.0; > = 1.0;
uniform float fDepthCompression < ui_category = "3. Doom Depth Engine"; ui_type = "slider"; ui_label = "Depth Range Squash"; ui_min = 0.001; ui_max = 1.0; > = 1.0;
uniform bool bFlipDepth < ui_category = "3. Doom Depth Engine"; ui_label = "Invert Z-Buffer"; > = true;

// ------------------------------------------------------------------------------------------------
// 2. HELPER FUNCTIONS
// ------------------------------------------------------------------------------------------------

float getLuminance(float3 rgb) { return dot(rgb, float3(0.2126, 0.7152, 0.0722)); }

float GetSmoothDepth(float2 uv) {
    if (bForceDoomLayers) {
        float3 color = tex2D(ReShade::BackBuffer, uv).rgb;
        float luma = getLuminance(color);
        return saturate(luma * fFakeDepthScale);
    }
    
    if (!bUseDepthBuffer) return 1.0;
    
    float d = ReShade::GetLinearizedDepth(uv);
    if (bFlipDepth) d = 1.0 - d;
    d = pow(max(0.0, d), fDepthCompression) * fDepthMultiplier;
    
    return max(0.0001, d);
}

// ------------------------------------------------------------------------------------------------
// 3. MAIN SHADER
// ------------------------------------------------------------------------------------------------

float4 PSHarmonicDetail(float4 pos : SV_Position, float2 uv : TexCoord) : SV_Target {
    float2 px = float2(1.0 / BUFFER_WIDTH, 1.0 / BUFFER_HEIGHT);
    float3 centerColor = tex2D(ReShade::BackBuffer, uv).rgb;
    float l_c = getLuminance(centerColor);
    float d_c = GetSmoothDepth(uv);
    
    // --- PREPARE STABLE SIGNALS (No Jitter) ---
    float2 offsets[4] = {
        float2(0.0, -px.y), // North
        float2(0.0, px.y),  // South
        float2(-px.x, 0.0), // West
        float2(px.x, 0.0)   // East
    };
    
    float3 taps[4];
    float3 blurred = 0.0;
    float3 cMin = centerColor;
    float3 cMax = centerColor;
    
    float depthDelta = 0.0;
    float lumaDelta = 0.0;

    // Unified loop with clean, stable sampling
    for(int i = 0; i < 4; i++) {
        float2 tapUV = saturate(uv + offsets[i]);
        
        // 1. Color Sampling
        taps[i] = tex2D(ReShade::BackBuffer, tapUV).rgb;
        blurred += taps[i];
        
        // 2. CAS Bounds Gathering
        cMin = min(cMin, taps[i]);
        cMax = max(cMax, taps[i]);
        
        // 3. Topographical Scan
        float d_tap = GetSmoothDepth(tapUV);
        float l_tap = getLuminance(taps[i]);
        depthDelta += abs(d_tap - d_c);
        lumaDelta += abs(l_tap - l_c);
    }
    
    blurred *= 0.25;

    // --- BUILD ISOLATION MASKS ---
    float edgeMask = smoothstep(fEdgeDepthThreshold * 0.5, fEdgeDepthThreshold * 2.0, depthDelta);
    float textureMask = (1.0 - edgeMask) * smoothstep(fTextureLumaThreshold * 0.5, fTextureLumaThreshold * 2.0, lumaDelta);
    
    if (u_debug_mode == 1) return float4(edgeMask, 0.0, textureMask, 1.0); 
    
    // --- TEXTURE PHASE: CAS ALGORITHM ---
    float3 cAmp = saturate(min(cMin, 2.0 - cMax) / cMax);
    float peak = -1.0 / lerp(8.0, 5.0, fHarmonicSharpen);
    float3 w = peak * cAmp;
    
    float3 casResult = (w * (taps[0] + taps[1] + taps[2] + taps[3]) + centerColor) / (1.0 + 4.0 * w);
    casResult = any(isnan(casResult)) ? centerColor : casResult; 
    
    // --- FINAL MIX ---
    float3 finalColor = centerColor;
    
    // Apply 2D Texture Sharpening
    finalColor = lerp(finalColor, casResult, textureMask);
    
    // Apply 3D Edge Anti-Aliasing
    finalColor = lerp(finalColor, blurred, edgeMask * fHarmonicAA);

    return float4(finalColor, 1.0);
}

technique MPR_Harmonic_Phase_Detail {
    pass MainRender {
        VertexShader = PostProcessVS;
        PixelShader = PSHarmonicDetail;
    }
}