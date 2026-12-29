// av1vt.m — 系统级 VideoToolbox AV1 硬编冒烟测试（VTCompressionSession 'av01'）
// 编译：clang -O2 -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework Foundation -o av1vt av1vt.m
// 用法：av1vt [宽] [高] [帧数]
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <VideoToolbox/VTDecompressionSession.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>

static int gFrames = 0;
static size_t gBytes = 0;
static OSStatus gLastErr = 0;
static VTDecompressionSessionRef gDec = NULL;
static int gDecFrames = 0;
static OSStatus gDecErr = 0;
static uint32_t gDecW = 0, gDecH = 0;

static void decCb(void *ctx, void *src, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef img, CMTime pts, CMTime dur)
{
    if (status != noErr) { gDecErr = status; return; }
    gDecFrames++;
    if (img && !gDecW) { gDecW = (uint32_t)CVPixelBufferGetWidth(img); gDecH = (uint32_t)CVPixelBufferGetHeight(img); }
}

static void cb(void *outCtx, void *srcCtx, OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef sbuf)
{
    if (status != noErr) { gLastErr = status; return; }
    gFrames++;
    if (sbuf) {
        CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sbuf);
        if (bb) gBytes += CMBlockBufferGetDataLength(bb);
        if (!gDec) {
            CMFormatDescriptionRef fmt = CMSampleBufferGetFormatDescription(sbuf);
            OSStatus ce = VTDecompressionSessionCreate(kCFAllocatorDefault, fmt, NULL, NULL, NULL, &gDec);
            if (ce != noErr || !gDec) { gDecErr = ce ? ce : -1; printf("VTDecompressionSessionCreate FAILED err=%d\n", (int)ce); return; }
            printf("decoder session created OK\n");
        }
        OSStatus de = VTDecompressionSessionDecodeFrameWithOutputHandler(gDec, sbuf, 0, NULL,
            ^(OSStatus st, VTDecodeInfoFlags fl, CVImageBufferRef img, CMTime pts, CMTime dur) {
                (void)fl; (void)pts; (void)dur;
                if (st == noErr && img) { gDecFrames++; if (!gDecW) { gDecW = (uint32_t)CVPixelBufferGetWidth(img); gDecH = (uint32_t)CVPixelBufferGetHeight(img); } }
                else if (st != noErr) gDecErr = st;
            });
        if (de != noErr) { gDecErr = de; printf("DecodeFrameWithOutputHandler err=%d\n", (int)de); }
    }
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        id<MTLDevice> mdev = MTLCreateSystemDefaultDevice();
        printf("MTLDevice = %s\n", mdev ? [[mdev name] UTF8String] : "(nil)");
        (void)mdev;
        int w = argc > 1 ? atoi(argv[1]) : 1280;
        int h = argc > 2 ? atoi(argv[2]) : 720;
        int n = argc > 3 ? atoi(argv[3]) : 60;
        OSStatus e;
        VTCompressionSessionRef s = NULL;
        NSDictionary *pbAttr = @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            (id)kCVPixelBufferWidthKey: @(w),
            (id)kCVPixelBufferHeightKey: @(h),
        };
        NSDictionary *spec = @{
            (id)kVTCompressionPropertyKey_RealTime: @YES,
            (id)kVTCompressionPropertyKey_ProfileLevel: (id)kVTProfileLevel_HEVC_Main_AutoLevel,
        };
        // 用 HEVC profile 常量只是占位，若被拒则退回无 spec。
        e = VTCompressionSessionCreate(kCFAllocatorDefault, w, h, kCMVideoCodecType_AV1, NULL,
                                       (__bridge CFDictionaryRef)pbAttr, NULL, cb, NULL, &s);
        if (e != noErr || !s) {
            printf("VTCompressionSessionCreate(av01) FAILED err=%d\n", (int)e);
            return 1;
        }
        printf("VTCompressionSessionCreate(av01) OK\n");
        (void)spec;
        VTSessionSetProperty(s, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
        VTSessionSetProperty(s, kVTCompressionPropertyKey_AverageBitRate, (__bridge CFNumberRef)@(8*1024*1024));
        VTSessionSetProperty(s, kVTCompressionPropertyKey_ExpectedFrameRate, (__bridge CFNumberRef)@(30));
        VTCompressionSessionPrepareToEncodeFrames(s);

        CFTypeRef encID = NULL;
        if (VTSessionCopyProperty(s, CFSTR("EncoderID"), NULL, &encID) == noErr && encID) {
            printf("EncoderID = %s\n", [[(__bridge NSString *)encID description] UTF8String]);
            CFRelease(encID);
        } else {
            printf("EncoderID property not present\n");
        }
        for (int i = 0; i < n; i++) {
            CVPixelBufferRef pb = NULL;
            NSDictionary *attr = @{
                (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
            };
            if (CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                    (__bridge CFDictionaryRef)attr, &pb) != kCVReturnSuccess || !pb) {
                printf("CVPixelBufferCreate failed at %d\n", i); break;
            }
            CVPixelBufferLockBaseAddress(pb, 0);
            uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(pb, 0);
            size_t ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
            uint8_t *uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1);
            size_t uvs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
            for (int r = 0; r < h; r++) memset(y + r*ys, (uint8_t)(i*3 + r/4), w);
            for (int r = 0; r < h/2; r++) memset(uv + r*uvs, 128, w);
            CVPixelBufferUnlockBaseAddress(pb, 0);
            CMTime pts = CMTimeMake(i, 30);
            e = VTCompressionSessionEncodeFrame(s, pb, pts, CMTimeMake(1, 30), NULL, NULL, NULL);
            CVPixelBufferRelease(pb);
            if (e != noErr) { printf("EncodeFrame %d err=%d\n", i, (int)e); break; }
        }
        VTCompressionSessionCompleteFrames(s, kCMTimeInvalid);
        if (gDec) { VTDecompressionSessionWaitForAsynchronousFrames(gDec); VTDecompressionSessionInvalidate(gDec); CFRelease(gDec); }
        printf("frames=%d/%d bytes=%zu lastErr=%d | vt-decoded=%d (%ux%u) decErr=%d\n", gFrames, n, gBytes, (int)gLastErr, gDecFrames, gDecW, gDecH, (int)gDecErr);
        CFRelease(s);
        return (gFrames == n && gLastErr == 0 && gDecFrames == n && gDecErr == 0) ? 0 : 1;
    }
}