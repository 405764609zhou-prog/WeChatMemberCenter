#import <Foundation/Foundation.h>
@class WXSettings;

FOUNDATION_EXPORT NSString * const WXMemberPurchaseKind;
FOUNDATION_EXPORT NSString * const WXMemberCreditKind;
FOUNDATION_EXPORT NSString * const WXMemberDebitKind;
FOUNDATION_EXPORT NSString * const WXMemberReferralKind;
FOUNDATION_EXPORT NSString * const WXMemberReturnKind;
FOUNDATION_EXPORT NSString * const WXMemberRedemptionKind;
FOUNDATION_EXPORT const NSInteger WXMemberSyncAmountLimit;
FOUNDATION_EXPORT NSInteger WXMemberParseDrawerAmount(NSString *text);

FOUNDATION_EXPORT BOOL WXRecognizesAccountingCommand(NSString *command, WXSettings *settings);
FOUNDATION_EXPORT NSDictionary *WXParseAccountingCommand(NSString *command, WXSettings *settings, NSString **problem);
