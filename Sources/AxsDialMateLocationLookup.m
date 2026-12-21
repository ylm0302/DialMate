#import "AxsDialMateLocationLookup.h"
#import "AxsDialMateLocationDatabase.h"
#import "AxsDialMateNumberSearch.h"
#import "AxsDialMatePaths.h"

static AxsDialMateLocationDatabase *axs_dialmate_database(void) {
    static AxsDialMateLocationDatabase *database;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *path = axs_dialmate_resourcePath(@"/Library/Application Support/DialMate/phonedata");
        NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
        if (data) database = [[AxsDialMateLocationDatabase alloc] initWithData:data];
    });
    return database;
}

NSString *axs_dialmate_locationForNumber(NSString *number) {
    return [axs_dialmate_database() axs_dialmate_locationForNumber:number] ?: axs_dialmate_landlineLocation(number);
}

void axs_dialmate_preloadLocations(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        axs_dialmate_database();
    });
}
