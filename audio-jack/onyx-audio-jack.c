// SPDX-License-Identifier: Apache-2.0
//
// onyx-audio-jack: picks the speaker or the headphone amplifier when the
// 3.5 mm jack changes (LineageOS 24 on 6.18, docs/PORTING_PLAN.md test 344).
//
// The AOSP AIDL audio HAL that onyx uses (com.android.hardware.audio.onyx)
// writes PCM 0 (DL1) and never touches the mixer, and both amplifiers hang off
// the MT6357 headphone outputs. The G2 HAL (device/amazon/onyx/audio-618/
// audio_hw.c, select_devices) switched the "Speaker" and "Headphone" pins and
// the analog gain from the stream's devices; this does the same from the
// jack, which mt6357-accdet reports as SW_HEADPHONE_INSERT
// (tools/patches/ack-6.18/0061). The gain is set before the pins, so that the
// headphones never get the speaker's gain (Headphone Volume: 10 is 0 dB;
// tests 185-186: 10 suits the speaker, 2 is already loud on headphones).
// Override with persist.vendor.onyx618.audio.{spk,hp}_gain as on G2.

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/input.h>
#include <sys/ioctl.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include <cutils/properties.h>
#include <log/log.h>
#include <tinyalsa/asoundlib.h>

#undef LOG_TAG
#define LOG_TAG "onyx-audio-jack"

#define BITS_PER_LONG_ (sizeof(long) * 8)
#define TEST_BIT(bit, array) (((array)[(bit) / BITS_PER_LONG_] >> ((bit) % BITS_PER_LONG_)) & 1)

enum { DEFAULT_SPK_GAIN = 10, DEFAULT_HP_GAIN = 2 };

static int open_jack(void) {
    DIR *dir = opendir("/dev/input");
    struct dirent *de;
    int found = -1;

    if (!dir)
        return -1;
    while (found < 0 && (de = readdir(dir))) {
        char path[PATH_MAX];
        unsigned long sw[SW_MAX / BITS_PER_LONG_ + 1] = {0};
        int fd;

        if (strncmp(de->d_name, "event", 5))
            continue;
        snprintf(path, sizeof(path), "/dev/input/%s", de->d_name);
        fd = open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0)
            continue;
        if (ioctl(fd, EVIOCGBIT(EV_SW, sizeof(sw)), sw) >= 0 && TEST_BIT(SW_HEADPHONE_INSERT, sw))
            found = fd;
        else
            close(fd);
    }
    closedir(dir);
    return found;
}

static bool jack_state(int fd) {
    unsigned long sw[SW_MAX / BITS_PER_LONG_ + 1] = {0};

    if (ioctl(fd, EVIOCGSW(sizeof(sw)), sw) < 0)
        return false;
    return TEST_BIT(SW_HEADPHONE_INSERT, sw);
}

static void set_int(struct mixer *mixer, const char *name, int value) {
    struct mixer_ctl *ctl = mixer_get_ctl_by_name(mixer, name);

    if (!ctl || mixer_ctl_set_value(ctl, 0, value) < 0) {
        ALOGE("cannot set %s to %d", name, value);
        return;
    }
    // Stereo controls (Headphone Volume) take the same value on both channels.
    for (unsigned int i = 1; i < mixer_ctl_get_num_values(ctl); i++)
        mixer_ctl_set_value(ctl, i, value);
}

static void route(bool headphones) {
    struct mixer *mixer;
    int gain = headphones
                   ? property_get_int32("persist.vendor.onyx618.audio.hp_gain", DEFAULT_HP_GAIN)
                   : property_get_int32("persist.vendor.onyx618.audio.spk_gain", DEFAULT_SPK_GAIN);

    // The sound card can come up after this service starts.
    for (int i = 0; !(mixer = mixer_open(0)); i++) {
        if (i == 60) {
            ALOGE("no mixer on card 0");
            return;
        }
        sleep(1);
    }
    ALOGI("%s, gain %d", headphones ? "headphones" : "speaker", gain);
    set_int(mixer, "Headphone Volume", gain);
    set_int(mixer, "Speaker Switch", !headphones);
    set_int(mixer, "Headphone Switch", headphones);
    mixer_close(mixer);
}

int main(void) {
    int fd;
    bool plugged;

    for (int i = 0; (fd = open_jack()) < 0; i++) {
        if (i == 60) {
            ALOGE("no input device with SW_HEADPHONE_INSERT");
            route(false);
            return 1;
        }
        sleep(1);
    }
    plugged = jack_state(fd);
    route(plugged);
    for (;;) {
        struct input_event ev[16];
        ssize_t n = read(fd, ev, sizeof(ev));

        if (n < 0) {
            if (errno == EINTR)
                continue;
            ALOGE("read: %s", strerror(errno));
            return 1;
        }
        for (size_t i = 0; i < n / sizeof(ev[0]); i++) {
            if (ev[i].type == EV_SW && ev[i].code == SW_HEADPHONE_INSERT &&
                !!ev[i].value != plugged) {
                plugged = ev[i].value;
                route(plugged);
            }
        }
    }
}
