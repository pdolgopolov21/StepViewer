#import <Foundation/Foundation.h>
#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface StepLoadResult : NSObject
@property(nonatomic, strong) SCNNode *node;
@property(nonatomic, assign) SCNVector3 minBounds;
@property(nonatomic, assign) SCNVector3 maxBounds;
@property(nonatomic, assign) double volumeMm3;
@end

@interface StepLoader : NSObject

+ (BOOL)exportToBinarySTLAtPath:(NSString *)inputPath
                   toOutputPath:(NSString *)outputPath
              linearDeflection:(double)linDefl
             angularDeflection:(double)angDefl
                         error:(NSError *_Nullable *_Nullable)error;

+ (nullable StepLoadResult *)
    loadStepFileAtPath:(NSString *)filePath
       progressHandler:(nullable void (^)(double progress,
                                          NSString *stage))progressHandler
          shouldCancel:(nullable BOOL (^)(void))shouldCancel;

+ (nullable StepLoadResult *)
    loadStepFileAtPath:(NSString *)filePath
           highQuality:(BOOL)highQuality
       progressHandler:(nullable void (^)(double progress,
                                          NSString *stage))progressHandler
          shouldCancel:(nullable BOOL (^)(void))shouldCancel;

+ (BOOL)convertCADFileAtPath:(NSString *)inputPath
                toOutputPath:(NSString *)outputPath
                   repairCAD:(BOOL)repairCAD
                       error:(NSError *_Nullable *_Nullable)error;

+ (void)clearCache;

@end

NS_ASSUME_NONNULL_END

