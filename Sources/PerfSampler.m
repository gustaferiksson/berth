#import "PerfSampler.h"
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <pthread.h>
#import <ptrauth.h>

// DEBUG perf harness only: an in-process main-thread sampler, because this host's tool shell hides the app from xctrace and sample.
enum { BerthMaxDepth = 160, BerthMaxSamples = 120000 };

static thread_act_t mainThread;
static uintptr_t stackTop;
static uintptr_t stackBottom;
static uintptr_t *frames;
static uint8_t *depths;
static uint64_t *stamps;
static _Atomic long count;
static _Atomic int running;
static pthread_t sampler;

static uintptr_t stripped(uintptr_t address) {
    return (uintptr_t)ptrauth_strip((void *)address, ptrauth_key_return_address);
}

static void *sample(void *unused) {
    while (running) {
        long index = count;
        if (index < BerthMaxSamples && thread_suspend(mainThread) == KERN_SUCCESS) {
            arm_thread_state64_t state;
            mach_msg_type_number_t stateCount = ARM_THREAD_STATE64_COUNT;
            int depth = 0;
            if (thread_get_state(mainThread, ARM_THREAD_STATE64, (thread_state_t)&state, &stateCount) == KERN_SUCCESS) {
                uintptr_t *slot = frames + index * BerthMaxDepth;
                slot[depth++] = stripped((uintptr_t)arm_thread_state64_get_pc(state));
                slot[depth++] = stripped((uintptr_t)arm_thread_state64_get_lr(state));
                uintptr_t fp = (uintptr_t)arm_thread_state64_get_fp(state);
                while (depth < BerthMaxDepth && fp >= stackBottom && fp + 16 <= stackTop && (fp & 7) == 0) {
                    uintptr_t next = ((uintptr_t *)fp)[0];
                    uintptr_t ret = stripped(((uintptr_t *)fp)[1]);
                    if (ret == 0) break;
                    slot[depth++] = ret;
                    if (next <= fp) break;
                    fp = next;
                }
            }
            thread_resume(mainThread);
            if (depth > 0) {
                depths[index] = (uint8_t)depth;
                stamps[index] = mach_absolute_time();
                count = index + 1;
            }
        }
        usleep(1000);
    }
    return NULL;
}

void berth_sampler_begin(void) {
    if (running) return;
    if (!frames) {
        frames = calloc((size_t)BerthMaxSamples * BerthMaxDepth, sizeof(uintptr_t));
        depths = calloc(BerthMaxSamples, 1);
        stamps = calloc(BerthMaxSamples, sizeof(uint64_t));
    }
    mainThread = mach_thread_self();
    pthread_t self = pthread_self();
    stackTop = (uintptr_t)pthread_get_stackaddr_np(self);
    stackBottom = stackTop - pthread_get_stacksize_np(self);
    count = 0;
    running = 1;
    pthread_create(&sampler, NULL, sample, NULL);
}

void berth_sampler_dump(const char *path) {
    if (!running) return;
    running = 0;
    pthread_join(sampler, NULL);
    FILE *out = fopen(path, "w");
    if (!out) return;
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    long total = count;
    for (long index = 0; index < total; index++) {
        fprintf(out, "s %llu", stamps[index] * base.numer / base.denom / 1000);
        for (int depth = 0; depth < depths[index]; depth++) fprintf(out, " %lx", frames[index * BerthMaxDepth + depth]);
        fputc('\n', out);
    }
    uint32_t images = _dyld_image_count();
    for (uint32_t image = 0; image < images; image++) {
        fprintf(out, "i %lx %s\n", (uintptr_t)_dyld_get_image_header(image), _dyld_get_image_name(image));
    }
    fclose(out);
}
