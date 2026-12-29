#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
int main(void) {
  @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    printf("device: %s\n", d ? [d.name UTF8String] : "(nil)");
    if (!d) return 1;
    id<MTLCommandQueue> q = [d newCommandQueue];
    NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
      "kernel void addone(device float *a [[buffer(0)]], uint i [[thread_position_in_grid]]) { a[i] = a[i] + 1.0f; }\n"
      "struct VOut { float4 p [[position]]; };\n"
      "vertex VOut vmain(uint vid [[vertex_id]]) { VOut o; float2 p[3] = {float2(0,0.5),float2(-0.5,-0.5),float2(0.5,-0.5)}; o.p = float4(p[vid],0,1); return o; }\n"
      "fragment float4 fmain() { return float4(0.2,0.6,0.9,1.0); }\n";
    NSError *err = nil;
    id<MTLLibrary> lib = [d newLibraryWithSource:src options:nil error:&err];
    if (!lib) { printf("library FAIL: %s\n", [[err description] UTF8String]); return 2; }
    id<MTLFunction> kf = [lib newFunctionWithName:@"addone"];
    id<MTLComputePipelineState> cps = [d newComputePipelineStateWithFunction:kf error:&err];
    if (!cps) { printf("compute pso FAIL: %s\n", [[err description] UTF8String]); return 3; }
    const int N = 1024;
    id<MTLBuffer> b = [d newBufferWithLength:N*sizeof(float) options:MTLResourceStorageModeShared];
    float *p = b.contents; for (int i=0;i<N;i++) p[i] = (float)i;
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
    [ce setComputePipelineState:cps]; [ce setBuffer:b offset:0 atIndex:0];
    [ce dispatchThreadgroups:MTLSizeMake(N/64,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
    [ce endEncoding]; [cb commit]; [cb waitUntilCompleted];
    int bad = 0; for (int i=0;i<N;i++) if (p[i] != (float)i + 1.0f) bad++;
    printf("compute addone: errors=%d (first=%.1f last=%.1f) cbErr=%s\n", bad, p[0], p[N-1], cb.error ? [[cb.error description] UTF8String] : "none");

    id<MTLFunction> vf = [lib newFunctionWithName:@"vmain"];
    id<MTLFunction> ff = [lib newFunctionWithName:@"fmain"];
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = vf; pd.fragmentFunction = ff;
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    id<MTLRenderPipelineState> rps = [d newRenderPipelineStateWithDescriptor:pd error:&err];
    if (!rps) { printf("render pso FAIL: %s\n", [[err description] UTF8String]); return 4; }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:256 height:256 mipmapped:NO];
    td.storageMode = MTLStorageModeShared; td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = tex; rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,1); rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    cb = [q commandBuffer]; id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rpd];
    [re setRenderPipelineState:rps]; [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [re endEncoding]; [cb commit]; [cb waitUntilCompleted];
    uint8_t px[4] = {0}; [tex getBytes:px bytesPerRow:256*4 fromRegion:MTLRegionMake2D(128,128,1,1) mipmapLevel:0];
    printf("render: cbErr=%s centerBGRA=%u,%u,%u,%u (expect ~51,153,229,255)\n", cb.error ? [[cb.error description] UTF8String] : "none", px[0],px[1],px[2],px[3]);
    int ok = (bad == 0 && !cb.error && px[0] > 215 && px[1] > 140 && px[1] < 165 && px[2] > 40 && px[2] < 70);
    printf("SMOKE %s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 5;
  }
}