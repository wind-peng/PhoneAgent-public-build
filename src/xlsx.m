// PhoneAgent:提取 .xlsx(Excel 表格)里的数据
// .xlsx 也是 zip 包,但数据结构比 Word 复杂:实际的文字大多存在"共享字符串表"(xl/sharedStrings.xml)里,
// 每个工作表(xl/worksheets/sheetN.xml)的单元格只存坐标(如 A1)和指向共享字符串表的编号(或内联的数字/公式结果)。
// 这里把它们拼回成一张张"文字表格"(按行列对齐、用 Tab 分隔),发给模型时能看出数据的行列关系。
#import "pa_internal.h"

// ---- 第一步:读共享字符串表(xl/sharedStrings.xml),每个 <si> 是一条字符串(拼接内部所有 <t>) ----
@interface XLSharedStringsDelegate : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *strings;
@property (nonatomic, strong) NSMutableString *cur;
@property (nonatomic) BOOL inText;
@end
@implementation XLSharedStringsDelegate
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)el namespaceURI:(NSString *)ns qualifiedName:(NSString *)qn attributes:(NSDictionary<NSString *, NSString *> *)attrs {
    if ([el isEqualToString:@"si"]) self.cur = [NSMutableString string];
    else if ([el isEqualToString:@"t"]) self.inText = YES;
}
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    if (self.inText && self.cur) [self.cur appendString:string];
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)el namespaceURI:(NSString *)ns qualifiedName:(NSString *)qn {
    if ([el isEqualToString:@"t"]) self.inText = NO;
    else if ([el isEqualToString:@"si"]) { [self.strings addObject:self.cur ?: @""]; self.cur = nil; }
}
@end

// ---- 第二步:读某张工作表(sheetN.xml),按行(<row>)、单元格(<c r="A1" t="s">)拼出文字表格 ----
// t="s" 表示单元格内容是共享字符串表的编号;没有 t 或 t="n" 是数字;其余类型(公式等)按原始文字处理。
@interface XLSheetDelegate : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSArray<NSString *> *shared;  // 共享字符串表
@property (nonatomic, strong) NSMutableArray<NSMutableArray<NSString *> *> *rows; // 结果:每行一个数组
@property (nonatomic, strong) NSMutableArray<NSString *> *curRow;
@property (nonatomic, copy) NSString *curType;  // 当前 <c> 的 t 属性
@property (nonatomic, strong) NSMutableString *curVal;
@property (nonatomic) BOOL inValue; // 是否在 <v> 或内联 <is><t> 里
@property (nonatomic) NSInteger curCol; // 当前单元格的列号(从 A=1 开始),用于补齐空单元格
@property (nonatomic) NSInteger lastCol;
@end
@implementation XLSheetDelegate
// 把 "C7" 这样的坐标转出列号(A=1, B=2 ... Z=26, AA=27...)
- (NSInteger)colFromRef:(NSString *)ref {
    NSInteger col = 0;
    for (NSUInteger i = 0; i < ref.length; i++) {
        unichar c = [ref characterAtIndex:i];
        if (c < 'A' || c > 'Z') break;
        col = col * 26 + (c - 'A' + 1);
    }
    return col;
}
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)el namespaceURI:(NSString *)ns qualifiedName:(NSString *)qn attributes:(NSDictionary<NSString *, NSString *> *)attrs {
    if ([el isEqualToString:@"row"]) { self.curRow = [NSMutableArray array]; self.lastCol = 0; }
    else if ([el isEqualToString:@"c"]) {
        self.curType = attrs[@"t"];
        self.curCol = attrs[@"r"].length ? [self colFromRef:attrs[@"r"]] : (self.lastCol + 1);
        // 补齐跳过的空单元格(比如上一个是 B 列,这个是 E 列,中间 C、D 补空字符串)
        for (NSInteger i = self.lastCol + 1; i < self.curCol; i++) [self.curRow addObject:@""];
        self.lastCol = self.curCol;
    } else if ([el isEqualToString:@"v"] || [el isEqualToString:@"t"]) { self.inValue = YES; self.curVal = [NSMutableString string]; }
}
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    if (self.inValue && self.curVal) [self.curVal appendString:string];
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)el namespaceURI:(NSString *)ns qualifiedName:(NSString *)qn {
    if ([el isEqualToString:@"v"] || [el isEqualToString:@"t"]) {
        self.inValue = NO;
        NSString *raw = self.curVal ?: @"";
        NSString *cellText = raw;
        if ([self.curType isEqualToString:@"s"]) {
            NSInteger idx = raw.integerValue;
            if (idx >= 0 && idx < (NSInteger)self.shared.count) cellText = self.shared[idx];
        }
        if ([el isEqualToString:@"v"]) [self.curRow addObject:cellText ?: @""];
    } else if ([el isEqualToString:@"c"]) {
        // 单元格没有 <v>(真的是空单元格),补一个空字符串占位,保持列对齐
        if ((NSInteger)self.curRow.count < self.curCol) [self.curRow addObject:@""];
    } else if ([el isEqualToString:@"row"]) {
        if (self.curRow.count) [self.rows addObject:self.curRow];
        self.curRow = nil;
    }
}
@end

// 把一张表格(行数组的数组)拼成 Tab 分隔的文字,去掉完全是空行的部分
static NSString *xlRowsToText(NSArray<NSArray<NSString *> *> *rows) {
    NSMutableString *out = [NSMutableString string];
    for (NSArray<NSString *> *row in rows) {
        BOOL allEmpty = YES;
        for (NSString *cell in row) if (cell.length) { allEmpty = NO; break; }
        if (allEmpty) continue;
        [out appendString:[row componentsJoinedByString:@"\t"]];
        [out appendString:@"\n"];
    }
    return out;
}

// 入口:给一份 .xlsx 文件的原始数据,返回所有工作表拼成的文字(每个 sheet 前面标注 Sheet 名);
// 读不出来时 *err 写明原因,返回 nil(不抛异常)
NSString *xlsxExtractText(NSData *xlsxData, NSString **err) {
    NSString *listErr = nil;
    NSArray<NSString *> *entries = paZipListEntries(xlsxData, &listErr);
    if (!entries.count) { if (err) *err = listErr ?: @"读取压缩包目录失败"; return nil; }

    // 共享字符串表(可能不存在:比如纯数字表格就没有这个文件)
    NSArray<NSString *> *shared = @[];
    NSData *ssXML = paZipReadEntry(xlsxData, @"xl/sharedStrings.xml", NULL);
    if (ssXML) {
        XLSharedStringsDelegate *ssd = [XLSharedStringsDelegate new];
        ssd.strings = [NSMutableArray array];
        NSXMLParser *p = [[NSXMLParser alloc] initWithData:ssXML];
        p.delegate = ssd;
        [p parse];
        shared = ssd.strings;
    }

    // 找出所有工作表文件,按文件名里的数字顺序排(sheet1.xml, sheet2.xml, ...)
    NSMutableArray<NSString *> *sheetFiles = [NSMutableArray array];
    for (NSString *e in entries)
        if ([e hasPrefix:@"xl/worksheets/sheet"] && [e hasSuffix:@".xml"]) [sheetFiles addObject:e];
    if (!sheetFiles.count) { if (err) *err = @"压缩包里没有工作表(可能不是有效的 Excel 文档)"; return nil; }
    [sheetFiles sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSInteger na = [[a stringByReplacingOccurrencesOfString:@"[^0-9]" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, a.length)] integerValue];
        NSInteger nb = [[b stringByReplacingOccurrencesOfString:@"[^0-9]" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, b.length)] integerValue];
        return na < nb ? NSOrderedAscending : (na > nb ? NSOrderedDescending : NSOrderedSame);
    }];

    NSMutableString *all = [NSMutableString string];
    int sheetNo = 0;
    for (NSString *file in sheetFiles) {
        sheetNo++;
        NSData *shXML = paZipReadEntry(xlsxData, file, NULL);
        if (!shXML) continue;
        XLSheetDelegate *sd = [XLSheetDelegate new];
        sd.shared = shared;
        sd.rows = [NSMutableArray array];
        NSXMLParser *p = [[NSXMLParser alloc] initWithData:shXML];
        p.delegate = sd;
        [p parse];
        NSString *text = xlRowsToText(sd.rows);
        if (!text.length) continue;
        [all appendFormat:@"【工作表 %d】\n%@\n", sheetNo, text];
        if (all.length > 30000) break; // 表格可能很大,提前截断避免占用过多 token
    }
    NSString *result = [all stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!result.length) { if (err) *err = @"工作表里没有可提取的数据"; return nil; }
    if (result.length > 30000) result = [[result substringToIndex:30000] stringByAppendingString:@"\n……(内容过长,已截断)"];
    return result;
}
