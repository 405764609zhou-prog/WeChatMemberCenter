#import <UIKit/UIKit.h>

@interface WXSalesSlipTemplates : NSObject
+ (NSArray<NSDictionary *> *)builtIns;
+ (NSDictionary *)parseJSON:(NSString *)text error:(NSError **)error;
+ (BOOL)validLibrary:(NSArray *)entries defaultID:(NSString *)defaultID;
+ (NSArray<NSDictionary *> *)allWithParameters:(NSDictionary *)params;
+ (NSDictionary *)activeWithParameters:(NSDictionary *)params;
+ (NSDictionary *)renderParameters:(NSDictionary *)params template:(NSDictionary *)design hidePrices:(BOOL)hide;
+ (NSDictionary *)parametersByDeletingTemplateID:(NSString *)identifier from:(NSDictionary *)params;
+ (NSString *)JSONForTemplate:(NSDictionary *)design;
+ (UIColor *)color:(NSString *)hex;
@end
