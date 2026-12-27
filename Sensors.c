// Temperatures: private IOHID API (method used by MiniWatts). Clock: timed instruction chain.
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdint.h>
#include <time.h>
#include <mach/mach.h>
#include "Sensors.h"

int read_temps(Reading *out, int max) {
    static void *client; static CFArrayRef (*services)(void *);
    static CFTypeRef (*prop)(void *, CFStringRef);
    static void *(*event)(void *, int64_t, int32_t, int64_t);
    static double (*value)(void *, int32_t);
    if (!client) {
        void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        if (!h) return 0;
        void *(*create)(CFAllocatorRef) = dlsym(h, "IOHIDEventSystemClientCreate");
        void (*match)(void *, CFDictionaryRef) = dlsym(h, "IOHIDEventSystemClientSetMatching");
        services = dlsym(h, "IOHIDEventSystemClientCopyServices");
        prop = dlsym(h, "IOHIDServiceClientCopyProperty");
        event = dlsym(h, "IOHIDServiceClientCopyEvent");
        value = dlsym(h, "IOHIDEventGetFloatValue");
        if (!create || !match || !services || !prop || !event || !value) return 0;
        client = create(kCFAllocatorDefault);
        if (!client) return 0;
        int page = 0xff00, usage = 5;
        const void *k[] = { CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage") };
        const void *v[] = { CFNumberCreate(0, kCFNumberIntType, &page), CFNumberCreate(0, kCFNumberIntType, &usage) };
        match(client, CFDictionaryCreate(0, k, v, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
    }
    CFArrayRef list = services(client);
    if (!list) return 0;
    int n = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(list) && n < max; i++) {
        void *s = (void *)CFArrayGetValueAtIndex(list, i);
        void *e = event(s, 15, 0, 0);
        if (!e) continue;
        double t = value(e, 15 << 16);
        CFRelease(e);
        CFTypeRef name = prop(s, CFSTR("Product"));
        if (name && t > 1 && t < 130 && CFGetTypeID(name) == CFStringGetTypeID()
            && CFStringGetCString(name, out[n].name, 64, kCFStringEncodingUTF8)) out[n++].celsius = t;
        if (name) CFRelease(name);
    }
    CFRelease(list);
    return n;
}

double cpu_ghz(void) {
    double best = 0;
    for (int r = 0; r < 3; r++) {
        uint64_t x = 0, one = 1, n = 1000000;
        uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        // 8 dependent register adds = 8 cycles per loop
        __asm__ volatile("1:\n"
            ".rept 8\n add %0, %0, %2\n .endr\n"
            "subs %1, %1, #1\n b.ne 1b\n"
            : "+r"(x), "+r"(n) : "r"(one) : "cc");
        uint64_t ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
        if (ns && 8e6 / ns > best) best = 8e6 / ns;
    }
    return best;
}

double ram_used(void) {
    vm_statistics64_data_t v;
    mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
    vm_size_t page = 0;
    host_t host = mach_host_self();
    host_page_size(host, &page);
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&v, &n) != KERN_SUCCESS) return 0;
    return ((double)v.active_count + v.wire_count + v.compressor_page_count) * page;
}
