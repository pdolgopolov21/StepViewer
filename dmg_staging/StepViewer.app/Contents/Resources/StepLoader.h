#import <Foundation/Foundation.h>
#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface StepLoader : NSObject
+ (nullable SCNNode *)loadStepFileAtPath:(NSString *)filePath;
@end

NS_ASSUME_NONNULL_END

