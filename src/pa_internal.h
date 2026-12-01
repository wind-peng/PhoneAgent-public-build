// PhoneAgent 主 App 内部共用的头文件(v0.9.2 起 main.m 拆成多个文件)
#pragma once

#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <signal.h>
#import <mach/mach.h>
#import <ReplayKit/ReplayKit.h>
#import <Speech/Speech.h>
#import <UserNotifications/UserNotifications.h>
#import <AudioToolbox/AudioToolbox.h>
#import <PhotosUI/PhotosUI.h>
#import <PDFKit/PDFKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "shared.h"

typedef void *IOHIDEventRef;
typedef void *IOHIDEventSystemClientRef;
enum { PAReqNone = 0, PAReqWaiting = 1, PAReqAllow = 2, PAReqAllowAll = 3, PAReqDeny = 4, PAReqStop = 5 };
#define MODEL_W 780
#define MODEL_H 1688

// ---- 跨文件共用的全局变量 ----
extern int gSwipeMode;
extern NSObject *gLock;
extern NSData *gFrame, *gNV12;
extern uint32_t gNW, gNH, gNFmt;
extern int gExtIS;
extern CFAbsoluteTime gFrameT, gHbT;
extern AVAudioPlayer *gPlayer;
extern NSMutableArray *gAgentLog;
extern volatile BOOL gBroadcastStopRequested;
extern RPSystemBroadcastPickerView *gPicker;
extern NSMutableArray *gRunLog;
extern NSString *gTaskStatus, *gTaskResultText, *gLastResultText, *gTaskDisplay, *gLastSpeechText;
extern NSArray *gRunImages;
extern NSMutableArray *gAttachImages, *gAttachNames;
extern NSMutableString *gAttachText;
extern volatile int gReqState;
extern NSString *gReqKind, *gReqText;
extern volatile BOOL gConfirmSkipThisTask;
extern NSMutableArray *gExpSteps;
extern NSString *gExpHint, *gExpReplayID;
extern BOOL gExpReplayAborted;
extern NSString *gToken;
extern volatile BOOL gAgentRunning;
extern volatile BOOL gEscalate;
extern int gStepNo;
extern BOOL gRunImagesSent;
extern NSString *gCurrentModel;
extern NSData *gPrevModelJPEG;

// ---- 跨文件共用的函数 ----
NSString *loadHID(void);
void sendFinger(double nx, double ny, int phase);
CGSize screenSize(void);
void doTap(double x, double y);
void doSwipe(double x1, double y1, double x2, double y2, int steps, int ms);
BOOL doCmdKey(uint32_t usage);
void doShiftKey(void);
BOOL doHomeKey(void);
NSString *loadShot(void);
BOOL broadcastAlive(void);
UIImage *takeScreenshot(NSString **err);
UIImage *resizeToWidth(UIImage *img, CGFloat width);
NSArray *ocrImage(UIImage *img, NSString **err);
NSString *diagReport(void);
BOOL openApp(NSString *bid);
void resumeKeepAlive(void);
NSString *setKeepAlive(BOOL on);
void agentRespond(int st);
NSArray *providerList(void);
void saveProviders(NSArray *list);
NSString *selectedProviderID(void);
NSString *providerDefault(NSString *pid, NSString *field);
NSString *provValue(NSString *pid, NSString *field);
void loadLLMConfig(NSString **key, NSString **base, NSString **model);
NSString *defaultSensitiveWords(void);
NSString *defaultBlockedApps(void);
NSArray *blockedApps(void);
BOOL confirmEnabled(void);
BOOL isBlockedApp(NSString *name, NSString *bid);
NSString *nearestItemText(NSArray *items, double x, double y);
NSString *classifyAction(NSString *target, NSString *risk, NSArray *items, double x, double y, int *category);
BOOL expEnabled(void);
BOOL expReplayEnabled(void);
NSMutableArray *expLoad(void);
void expSave(NSArray *arr);
NSMutableDictionary *expFind(NSString *task, double *score);
NSString *expStepDesc(NSDictionary *st);
NSString *expHintFor(NSString *task);
void expRecord(NSDictionary *step);
NSArray *expAnchors(NSArray *items);
void expFinish(NSString *task, NSString *status);
NSString *frameKey(void);
NSString *startServer(void);
void agentSay(NSString *m);
void axProbeAfterDelay(void); // v0.9.29 无障碍树探测
NSArray *axReadScreen(NSString *frontBid, int *msOut, NSString **howOut); // v0.9.31
void doLongPress(double x, double y, int ms);
NSString *bundleForAppName(NSString *name, NSString **info);
NSString *agPostOnce(NSString *base, NSString *key, NSDictionary *body, BOOL honorStop, double timeout, NSString **finish, NSString **err);
NSString *agPostResponsesOnce(NSString *base, NSString *key, NSDictionary *body, double timeout, NSString **err); // deepseek-v4-pro 专用,走 /responses 接口(支持官方 web_search 联网工具)
BOOL llmErrRetryable(NSString *err);
NSDictionary *callLLM(NSString *base, NSString *key, NSString *model, NSArray *messages, NSString **err);
NSString *memoryText(void);
NSArray *hybridMessages(NSString *task, NSString *history, UIImage *img, NSArray *items, NSString **err);
void testReminder(void);
void agentRun(NSString *task, NSString *base, NSString *key, NSString *model);

// ---- v0.9.6 ----
extern volatile BOOL gEffortLow, gEffortHigh;
extern BOOL gUseTools;
extern NSString *gFrozenSystem;
extern NSDictionary *gResumeCP;
BOOL paOn(NSString *key, BOOL def);
// v0.9.67 小窗模式(pawin.m)
BOOL winEnabled(void);
BOOL winActive(void);
NSString *winBid(void);
BOOL winTouchBlocked(void);
BOOL winMapNorm(double *nx, double *ny); // v0.9.79:NO=读不到小窗位置,这次触摸不发
extern BOOL gWNoKill;
BOOL winOpen(NSString *bid, NSString **note);
void winClose(void);
void winKill(NSString *bid);
UIImage *winSnapshot(NSString **err);
void winSetHud(void);
void winSlotScale(int i, double k);
void winCloseBid(NSString *bid);
UIView *hudSlotContent(int i);
void hudSlotHide(int i);
void hudSlotMark(int i, BOOL cur);
double hudSlotScale(int i);
CGPoint hudSlotOrigin(int i);
void winRefreshOrigin(void);
// lab14 悬浮层(pahud.m)
int paHudMain(int argc, char *argv[]);
int paHudExitMain(void);
NSString *hudStop(void);
NSString *hudReadLog(void);
// v0.9.73 悬浮层模式:PhoneAgent ↔ 悬浮层进程
BOOL hudGeo(double *ox, double *oy, double *k);
void hudWriteGeo(double ox, double oy, double k);
BOOL hudRemoteOpen(NSString *bid, NSString **note);
void hudRemoteClose(NSString *bid);
UIImage *hudRemoteSnapshot(NSString **err);
void winShutdown(void);
void winSetFallback(BOOL on);
BOOL winFallbackOn(void);
BOOL winSkipped(NSString *bid);
void winSkipAdd(NSString *bid);
BOOL winFallbackCast(void);
int axBroadcastButton(CGPoint *center);
BOOL axFindButton(NSArray *labels, CGPoint *center);
void touchAdjust(double *x, double *y);
void doTapRaw(double x, double y);
void doSwipeSmooth(double x1, double y1, double x2, double y2, int ms, int holdMs);
NSData *frameThumb(NSData *jpeg);
int thumbChangedCells(NSData *a, NSData *b);
int thumbTotalCells(void);
NSData *currentFrame(CFAbsoluteTime *t);
void waitScreenSettle(double minWait, double cap);
NSString *defaultPopupWords(void);
NSArray *popupWords(void);
NSDictionary *popupTarget(NSArray *items);
NSArray *detectIcons(UIImage *img, NSArray *textItems);
NSArray *detectInputBoxes(UIImage *img, NSArray *textItems);
void cpSave(NSDictionary *d);
NSDictionary *cpLoad(void);
void cpClear(void);
double healthCheckDelay(void);
void healthReset(void);
void keepAliveTaskStart(void);
void keepAliveTaskStop(void);
BOOL waitForNetwork(NSString *base, double maxWait);
void lessonSave(NSString *task, NSString *lesson);
NSString *lessonHintFor(NSString *task);
void llmTaskReset(void);
void llmActiveConfig(NSString **base, NSString **key, NSString **model);
NSString *effectiveModel(NSString *model);
NSData *encodeForModel(UIImage *img, BOOL hq);
NSArray *hybridMessages2(NSString *task, NSString *history, UIImage *img, NSData *jpgPre, UIImage *prevImg, NSArray *items,
                         BOOL includeImage, BOOL hq, NSString **err);

// v0.9.6r Token 统计
void tokAdd(id usage);
extern NSString *gTokTag; // v0.9.21:当前这次模型调用的用途(写进每步 Token 明细)
void tokReset(void);
NSString *tokSummary(BOOL total);
void tokClearTotal(void);
NSString *llmCacheTest(void); // v0.9.22
// v0.9.7 OCR 精确模式闪退保护
extern BOOL gOCRGuardTripped;
BOOL ocrCrashGuardCheck(void);
BOOL ocrAccurateOn(void);
// v0.9.18 OCR 自检
NSString *ocrSelfTest(void (^progress)(NSString *soFar));
NSString *ocrClearCache(void);
// v1.0:从 .docx 提取正文文字(自己解 zip + 解 Word XML,不需要第三方库)
NSString *docxExtractText(NSData *docxData, NSString **err);
// v1.0:最小化 ZIP 读取(docx.m/xlsx.m 共用)
NSData *paZipReadEntry(NSData *zip, NSString *entryName, NSString **err);
NSArray<NSString *> *paZipListEntries(NSData *zip, NSString **err);
// v1.0:从 .xlsx 提取表格文字(共享字符串表 + 各工作表单元格,拼成 Tab 分隔的文字表格)
NSString *xlsxExtractText(NSData *xlsxData, NSString **err);
