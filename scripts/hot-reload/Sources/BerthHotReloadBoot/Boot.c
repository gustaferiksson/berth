#include "BerthHotReloadBoot.h"

__attribute__((constructor)) static void boot(void) {
    berth_hot_reload_install();
}
