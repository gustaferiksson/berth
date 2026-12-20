#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

void berth_sampler_begin(void);
void berth_sampler_dump(const char *path);
void berth_hosting_layouts_install(BOOL tracksInvalidations);
NSString *berth_hosting_layouts_drain(void);
NSString *berth_hosting_invalidations_drain(void);

NS_ASSUME_NONNULL_END
