typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
typedef unsigned long u64;
typedef long i64;

#define SYS_ioctl 29
#define SYS_openat 56
#define SYS_write 64
#define SYS_exit 93
#define SYS_nanosleep 101

#define AT_FDCWD -100
#define O_WRONLY 1
#define O_NONBLOCK 04000

#define UI_DEV_CREATE  0x5501
#define UI_SET_EVBIT   0x40045564
#define UI_SET_KEYBIT  0x40045565
#define UI_SET_ABSBIT  0x40045567
#define UI_SET_PROPBIT 0x4004556e

#define EV_SYN 0x00
#define EV_KEY 0x01
#define EV_ABS 0x03

#define BTN_LEFT 0x110
#define BTN_TOOL_FINGER 0x145
#define BTN_TOOL_QUADTAP 0x14f
#define BTN_TOUCH 0x14a
#define BTN_TOOL_DOUBLETAP 0x14d
#define BTN_TOOL_TRIPLETAP 0x14e

#define ABS_X 0x00
#define ABS_Y 0x01
#define ABS_MT_SLOT 0x2f
#define ABS_MT_POSITION_X 0x35
#define ABS_MT_POSITION_Y 0x36
#define ABS_MT_TRACKING_ID 0x39

#define INPUT_PROP_POINTER 0x00

struct input_id {
    u16 bustype;
    u16 vendor;
    u16 product;
    u16 version;
};

#define ABS_CNT 64
struct uinput_user_dev {
    char name[80];
    struct input_id id;
    u32 ff_effects_max;
    int absmax[ABS_CNT];
    int absmin[ABS_CNT];
    int absfuzz[ABS_CNT];
    int absflat[ABS_CNT];
};

struct timespec {
    i64 tv_sec;
    i64 tv_nsec;
};

static inline i64 syscall3(i64 n, i64 a, i64 b, i64 c) {
    register i64 x8 __asm__("x8") = n;
    register i64 x0 __asm__("x0") = a;
    register i64 x1 __asm__("x1") = b;
    register i64 x2 __asm__("x2") = c;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2) : "memory");
    return x0;
}

static inline i64 syscall4(i64 n, i64 a, i64 b, i64 c, i64 d) {
    register i64 x8 __asm__("x8") = n;
    register i64 x0 __asm__("x0") = a;
    register i64 x1 __asm__("x1") = b;
    register i64 x2 __asm__("x2") = c;
    register i64 x3 __asm__("x3") = d;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3) : "memory");
    return x0;
}

void _start(void) {
    int fd = (int)syscall4(SYS_openat, AT_FDCWD, (i64)"/dev/uinput", O_WRONLY | O_NONBLOCK, 0);
    if (fd < 0) syscall3(SYS_exit, 1, 0, 0);

    syscall3(SYS_ioctl, fd, UI_SET_EVBIT, EV_SYN);
    syscall3(SYS_ioctl, fd, UI_SET_EVBIT, EV_KEY);
    syscall3(SYS_ioctl, fd, UI_SET_EVBIT, EV_ABS);

    syscall3(SYS_ioctl, fd, UI_SET_KEYBIT, BTN_LEFT);
    syscall3(SYS_ioctl, fd, UI_SET_KEYBIT, BTN_TOUCH);
    syscall3(SYS_ioctl, fd, UI_SET_KEYBIT, BTN_TOOL_FINGER);
    syscall3(SYS_ioctl, fd, UI_SET_KEYBIT, BTN_TOOL_DOUBLETAP);
    syscall3(SYS_ioctl, fd, UI_SET_KEYBIT, BTN_TOOL_TRIPLETAP);
    syscall3(SYS_ioctl, fd, UI_SET_KEYBIT, BTN_TOOL_QUADTAP);
    syscall3(SYS_ioctl, fd, UI_SET_KEYBIT, 0x148);

    syscall3(SYS_ioctl, fd, UI_SET_ABSBIT, ABS_X);
    syscall3(SYS_ioctl, fd, UI_SET_ABSBIT, ABS_Y);
    syscall3(SYS_ioctl, fd, UI_SET_ABSBIT, ABS_MT_SLOT);
    syscall3(SYS_ioctl, fd, UI_SET_ABSBIT, ABS_MT_POSITION_X);
    syscall3(SYS_ioctl, fd, UI_SET_ABSBIT, ABS_MT_POSITION_Y);
    syscall3(SYS_ioctl, fd, UI_SET_ABSBIT, ABS_MT_TRACKING_ID);

    syscall3(SYS_ioctl, fd, UI_SET_PROPBIT, INPUT_PROP_POINTER);

    struct uinput_user_dev dev;
    u8 *p = (u8 *)&dev;
    for (int i = 0; i < (int)sizeof(dev); i++) p[i] = 0;

    const char *name = "sec_touchpad";
    for (int i = 0; name[i]; i++) dev.name[i] = name[i];
    dev.id.bustype = 0x06; // BUS_VIRTUAL
    dev.id.vendor = 0x04e8;
    dev.id.product = 0x0001;
    dev.id.version = 1;

    dev.absmax[ABS_X] = 1080;
    dev.absmax[ABS_Y] = 2400;
    dev.absmax[ABS_MT_SLOT] = 9;
    dev.absmax[ABS_MT_POSITION_X] = 1080;
    dev.absmax[ABS_MT_POSITION_Y] = 2400;
    dev.absmax[ABS_MT_TRACKING_ID] = 65535;

    if (syscall3(SYS_write, fd, (i64)&dev, sizeof(dev)) < 0)
        syscall3(SYS_exit, 2, 0, 0);

    if (syscall3(SYS_ioctl, fd, UI_DEV_CREATE, 0) < 0)
        syscall3(SYS_exit, 3, 0, 0);

    struct timespec ts = { 3600, 0 };
    for (;;) {
        syscall3(SYS_nanosleep, (i64)&ts, 0, 0);
    }
}
