// devbench.m — 新进程 Metal 驱动初始化 + 首个 compute 管线编译微基准
// 编译: clang -O2 -fobjc-arc -framework Foundation -framework Metal -o devbench devbench.m
// 用法: ./devbench   (输出 dev_ms / pipe_ms / total_ms 与设备名)
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <time.h>
static double now_ms(void){ struct timespec ts; clock_gettime(CLOCK_MONOTONIC,&ts); return ts.tv_sec*1000.0+ts.tv_nsec/1e6; }
int main(void){ @autoreleasepool {
  double t0=now_ms();
  id<MTLDevice> d=MTLCreateSystemDefaultDevice();
  double t1=now_ms();
  if(!d){ printf("nil\n"); return 1; }
  id<MTLCommandQueue> q=[d newCommandQueue]; (void)q;
  NSError *e=nil;
  id<MTLLibrary> lib=[d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\nkernel void k(device float*a[[buffer(0)]],uint i[[thread_position_in_grid]]){a[i]+=1.0f;}\n" options:nil error:&e];
  id<MTLFunction> f=[lib newFunctionWithName:@"k"];
  id<MTLComputePipelineState> ps=[d newComputePipelineStateWithFunction:f error:&e];
  double t2=now_ms();
  printf("dev_ms=%.2f pipe_ms=%.2f total_ms=%.2f name=%s\n", t1-t0, t2-t1, t2-t0, d.name.UTF8String);
  return ps?0:2;
} }