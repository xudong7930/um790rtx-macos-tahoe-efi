/*
 * PhxEC —— 只读读取 UM790 主板 EC 的 CPU 温度
 *
 * 实测结论（2026-12-26，三态对照实验）：
 *   0x08 : Windows 侧在此（空闲 38 / 满载 91），但 macOS 下恒为 0 —— 该槽位由
 *          BIOS/Windows 暗路写入，macOS 无人喂，废弃不用。
 *   0x09 : macOS 下的真实 CPU 温度（空闲 64 / 满载 78 / 冷却 60），本 kext 读它。
 *   0x04 / 0x05 : 供电/板载温度（50-56），只作参考。
 *   0x13-0x27   : 风扇曲线静态表，全程不变。
 *
 * 安全原则：只读；采样前确认 EC 空闲；每 2 秒只读 4 个字节；开机 10 秒后才开始。
 */

#include <IOKit/IOService.h>
#include <IOKit/IOWorkLoop.h>
#include <IOKit/IOTimerEventSource.h>
#include <mach/kmod.h>

extern "C" kern_return_t PhxEC_start(kmod_info_t *ki, void *data) { return KERN_SUCCESS; }
extern "C" kern_return_t PhxEC_stop(kmod_info_t *ki, void *data)  { return KERN_SUCCESS; }
extern "C" {
KMOD_EXPLICIT_DECL(com.phx.PhxEC, "1.3.0", PhxEC_start, PhxEC_stop)
}

#define EC_SC        0x66
#define EC_DATA      0x62
#define EC_ST_IBF    0x02
#define EC_ST_OBF    0x01
#define EC_CMD_READ  0x80

#define EC_SPIN_MAX  2000
#define SAMPLE_MS    2000
#define DUMP_EVERY   30      /* 每 30 个 tick（60 秒）重 dump 一次 0x00-0x3F */

static inline unsigned char ec_inb(unsigned short port)
{
    unsigned char v;
    __asm__ __volatile__("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

static inline void ec_outb(unsigned char v, unsigned short port)
{
    __asm__ __volatile__("outb %0, %1" :: "a"(v), "Nd"(port));
}

class PhxEC : public IOService
{
    OSDeclareDefaultStructors(PhxEC)
    typedef IOService super;

private:
    IOWorkLoop        *fWorkLoop;
    IOTimerEventSource*fTimer;
    IOLock            *fLock;

    unsigned long long fOk, fSkip, fFail;
    unsigned long long fCpu, fT04, fT05, fT08;
    unsigned long long fStatus, fDumps, fTick;

    bool     ecIdle(void);
    int      ecReadByte(unsigned char addr, unsigned char *out);
    void     sample(void);
    void     tick(void);

public:
    virtual bool     start(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual void     stop(IOService *provider) APPLE_KEXT_OVERRIDE;
    virtual void     free(void) APPLE_KEXT_OVERRIDE;
};

OSDefineMetaClassAndStructors(PhxEC, IOService)

bool PhxEC::ecIdle(void)
{
    for (int i = 0; i < EC_SPIN_MAX; i++) {
        if ((ec_inb(EC_SC) & (EC_ST_IBF | EC_ST_OBF)) == 0)
            return true;
        IODelay(5);
    }
    return false;
}

int PhxEC::ecReadByte(unsigned char addr, unsigned char *out)
{
    if (!ecIdle())
        return -1;

    for (int i = 0; i < EC_SPIN_MAX; i++) {
        if (!(ec_inb(EC_SC) & EC_ST_IBF)) break;
        if (i == EC_SPIN_MAX - 1) return -2;
        IODelay(5);
    }
    ec_outb(EC_CMD_READ, EC_SC);

    for (int i = 0; i < EC_SPIN_MAX; i++) {
        if (!(ec_inb(EC_SC) & EC_ST_IBF)) break;
        if (i == EC_SPIN_MAX - 1) return -2;
        IODelay(5);
    }
    ec_outb(addr, EC_DATA);

    for (int i = 0; i < EC_SPIN_MAX; i++) {
        if (ec_inb(EC_SC) & EC_ST_OBF) {
            *out = ec_inb(EC_DATA);
            return 0;
        }
        IODelay(5);
    }
    return -2;
}

void PhxEC::sample(void)
{
    unsigned char v_cpu = 0, v4 = 0, v5 = 0, v8 = 0, st = 0;
    unsigned char blk[64];
    int r, i, okall;

    IOLockLock(fLock);

    st = ec_inb(EC_SC);
    fStatus = st;

    r = ecReadByte(0x09, &v_cpu);        /* 主温度：macOS 下真实 CPU 温度 */
    if (r == 0) fCpu = v_cpu;

    if (ecReadByte(0x04, &v4) == 0) fT04 = v4;
    if (ecReadByte(0x05, &v5) == 0) fT05 = v5;
    if (ecReadByte(0x08, &v8) == 0) fT08 = v8;

    if (r != 0) {
        if (r == -1) fSkip++; else fFail++;
    } else {
        fOk++;
    }

    fTick++;
    if ((fTick % DUMP_EVERY) == 0) {
        okall = 0;
        for (i = 0; i < 64; i++) {
            if (ecReadByte((unsigned char)i, &blk[i]) != 0) { okall = -1; break; }
        }
        if (okall == 0) {
            setProperty("phx-ec-block", blk, 64);
            fDumps++;
        }
    }

    IOLockUnlock(fLock);

    setProperty("phx-cpu-temp", (unsigned long long)fCpu, 32);   /* 0x09 */
    setProperty("phx-temp-04",  fT04, 32);
    setProperty("phx-temp-05",  fT05, 32);
    setProperty("phx-temp-08",  fT08, 32);
    setProperty("phx-ec-st",    fStatus, 32);
    setProperty("phx-ec-ok",    fOk,   64);
    setProperty("phx-ec-skip",  fSkip, 64);
    setProperty("phx-ec-fail",  fFail, 64);
    setProperty("phx-ec-dumps", fDumps, 32);
}

void PhxEC::tick(void)
{
    sample();
    if (fTimer)
        fTimer->setTimeoutMS(SAMPLE_MS);
}

bool PhxEC::start(IOService *provider)
{
    if (!super::start(provider))
        return false;

    fLock = IOLockAlloc();
    if (!fLock)
        return false;

    fWorkLoop = IOWorkLoop::workLoop();
    if (!fWorkLoop)
        return false;

    fTimer = IOTimerEventSource::timerEventSource(this,
                 OSMemberFunctionCast(IOTimerEventSource::Action, this, &PhxEC::tick));
    if (!fTimer)
        return false;

    if (fWorkLoop->addEventSource(fTimer) != kIOReturnSuccess)
        return false;

    setProperty("phx-ec-version", "1.3");
    setProperty("phx-ec-sensor",  "cpu=EC 0x09, vrm=0x04/0x05, slot08 unused on macOS");
    registerService();

    fTimer->setTimeoutMS(10000);   /* 开机 10 秒后再开始采样 */
    return true;
}

void PhxEC::stop(IOService *provider)
{
    if (fTimer) {
        fTimer->cancelTimeout();
        if (fWorkLoop)
            fWorkLoop->removeEventSource(fTimer);
        fTimer->release();
        fTimer = NULL;
    }
    if (fWorkLoop) {
        fWorkLoop->release();
        fWorkLoop = NULL;
    }
    super::stop(provider);
}

void PhxEC::free(void)
{
    if (fLock) {
        IOLockFree(fLock);
        fLock = NULL;
    }
    super::free();
}
