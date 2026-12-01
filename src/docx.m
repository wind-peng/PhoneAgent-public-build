// PhoneAgent:提取 .docx(Word 文档)里的文字
// .docx 本质是个 zip 包,里面 word/document.xml 装着正文。这里自己写最小的 zip 读取(系统没有现成的解压 API 给 Foundation 用),
// 配合系统自带的 zlib(libz)做 DEFLATE 解压,再用 NSXMLParser 把 <w:t> 文本节点连起来,不需要引入任何第三方库。
#import "pa_internal.h"
#import <zlib.h>

static uint16_t dxRd16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t dxRd32(const uint8_t *p) { return (uint32_t)(p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24)); }

// 原始 DEFLATE 解压(zip 内部用的是不带 zlib/gzip 头的裸 deflate,windowBits 传负数表示裸格式)
static NSData *dxInflateRaw(const uint8_t *src, uint32_t srcLen, uint32_t hintSize, NSString **err) {
    z_stream strm; memset(&strm, 0, sizeof strm);
    if (inflateInit2(&strm, -15) != Z_OK) { if (err) *err = @"zlib 初始化失败"; return nil; }
    NSMutableData *out = [NSMutableData dataWithCapacity:MAX(hintSize, (uint32_t)4096)];
    uint8_t buf[16384];
    strm.next_in = (Bytef *)src;
    strm.avail_in = srcLen;
    int ret = Z_OK;
    do {
        strm.next_out = buf;
        strm.avail_out = sizeof buf;
        ret = inflate(&strm, Z_NO_FLUSH);
        if (ret != Z_OK && ret != Z_STREAM_END && ret != Z_BUF_ERROR) {
            inflateEnd(&strm);
            if (err) *err = [NSString stringWithFormat:@"解压失败(zlib 错误 %d)", ret];
            return nil;
        }
        NSUInteger produced = sizeof(buf) - strm.avail_out;
        if (produced) [out appendBytes:buf length:produced];
        if (ret == Z_BUF_ERROR && strm.avail_in == 0) break; // 没有更多输入也没法再产出了
    } while (ret != Z_STREAM_END);
    inflateEnd(&strm);
    return out;
}

// 在 zip 里找到某个条目(比如 word/document.xml),解出它的原始字节。走标准的"先读中心目录,再按偏移量读本地头"流程。
static NSData *dxZipReadEntry(NSData *zip, NSString *entryName, NSString **err) {
    if (zip.length < 22) { if (err) *err = @"文件太小,不是有效的压缩包"; return nil; }
    const uint8_t *base = zip.bytes;
    NSInteger len = (NSInteger)zip.length;
    NSInteger eocd = -1;
    NSInteger searchStart = MAX((NSInteger)0, len - 66000);
    for (NSInteger i = len - 22; i >= searchStart; i--) {
        if (base[i] == 0x50 && base[i + 1] == 0x4B && base[i + 2] == 0x05 && base[i + 3] == 0x06) { eocd = i; break; }
    }
    if (eocd < 0) { if (err) *err = @"找不到 ZIP 目录(文件可能已损坏或不是压缩包)"; return nil; }
    uint16_t totalEntries = dxRd16(base + eocd + 10);
    uint32_t cdOffset = dxRd32(base + eocd + 16);
    if ((NSInteger)cdOffset >= len) { if (err) *err = @"ZIP 目录偏移无效"; return nil; }

    NSInteger pos = (NSInteger)cdOffset;
    uint32_t foundLocalOffset = 0, foundCompSize = 0, foundUncompSize = 0; uint16_t foundMethod = 0, foundFlags = 0;
    BOOL found = NO;
    for (int e = 0; e < totalEntries; e++) {
        if (pos + 46 > len) break;
        if (!(base[pos] == 0x50 && base[pos + 1] == 0x4B && base[pos + 2] == 0x01 && base[pos + 3] == 0x02)) break;
        uint16_t flags = dxRd16(base + pos + 8);
        uint16_t method = dxRd16(base + pos + 10);
        uint32_t compSize = dxRd32(base + pos + 20);
        uint32_t uncompSize = dxRd32(base + pos + 24);
        uint16_t nameLen = dxRd16(base + pos + 28);
        uint16_t extraLen = dxRd16(base + pos + 30);
        uint16_t commentLen = dxRd16(base + pos + 32);
        uint32_t localOffset = dxRd32(base + pos + 42);
        if (pos + 46 + nameLen > len) break;
        NSString *name = [[NSString alloc] initWithBytes:base + pos + 46 length:nameLen encoding:NSUTF8StringEncoding];
        if ([name isEqualToString:entryName]) {
            found = YES; foundLocalOffset = localOffset; foundMethod = method;
            foundCompSize = compSize; foundUncompSize = uncompSize; foundFlags = flags;
            break;
        }
        pos += 46 + nameLen + extraLen + commentLen;
    }
    if (!found) { if (err) *err = [NSString stringWithFormat:@"压缩包里没有 %@(可能不是有效的 Office 文档)", entryName]; return nil; }
    if (foundFlags & 0x1) { if (err) *err = @"文档已加密,无法读取"; return nil; }

    NSInteger lp = (NSInteger)foundLocalOffset;
    if (lp + 30 > len) { if (err) *err = @"本地文件头越界"; return nil; }
    if (!(base[lp] == 0x50 && base[lp + 1] == 0x4B && base[lp + 2] == 0x03 && base[lp + 3] == 0x04)) {
        if (err) *err = @"本地文件头签名不对"; return nil;
    }
    uint16_t lNameLen = dxRd16(base + lp + 26);
    uint16_t lExtraLen = dxRd16(base + lp + 28);
    NSInteger dataStart = lp + 30 + lNameLen + lExtraLen;
    if (dataStart < 0 || dataStart + (NSInteger)foundCompSize > len) { if (err) *err = @"数据越界"; return nil; }

    if (foundMethod == 0) return [NSData dataWithBytes:base + dataStart length:foundCompSize];
    if (foundMethod == 8) return dxInflateRaw(base + dataStart, foundCompSize, foundUncompSize, err);
    if (err) *err = [NSString stringWithFormat:@"不支持的压缩方式(%d)", foundMethod];
    return nil;
}

// 把 word/document.xml 的 <w:t> 文本节点连起来;<w:p> 段落结束换行,<w:tab/> 当 tab,<w:br/> 当换行
@interface DXWordXMLDelegate : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableString *out;
@property (nonatomic) BOOL inText;
@end
@implementation DXWordXMLDelegate
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)el namespaceURI:(NSString *)ns qualifiedName:(NSString *)qn attributes:(NSDictionary<NSString *, NSString *> *)attrs {
    if ([el isEqualToString:@"w:t"]) self.inText = YES;
    else if ([el isEqualToString:@"w:tab"]) [self.out appendString:@"\t"];
    else if ([el isEqualToString:@"w:br"] || [el isEqualToString:@"w:cr"]) [self.out appendString:@"\n"];
}
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    if (self.inText) [self.out appendString:string];
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)el namespaceURI:(NSString *)ns qualifiedName:(NSString *)qn {
    if ([el isEqualToString:@"w:t"]) self.inText = NO;
    else if ([el isEqualToString:@"w:p"]) [self.out appendString:@"\n"];
}
@end

// 入口:给一份 .docx 文件的原始数据,返回正文文字;读不出来时 *err 写明原因,返回 nil(不抛异常)
NSString *docxExtractText(NSData *docxData, NSString **err) {
    NSString *zipErr = nil;
    NSData *xml = dxZipReadEntry(docxData, @"word/document.xml", &zipErr);
    if (!xml) { if (err) *err = zipErr ?: @"读取失败"; return nil; }
    DXWordXMLDelegate *delegate = [DXWordXMLDelegate new];
    delegate.out = [NSMutableString string];
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:xml];
    parser.delegate = delegate;
    parser.shouldProcessNamespaces = NO;
    BOOL ok = [parser parse];
    NSString *text = [delegate.out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!ok && !text.length) { if (err) *err = parser.parserError.localizedDescription ?: @"XML 解析失败"; return nil; }
    if (!text.length) { if (err) *err = @"文档里没有可提取的文字"; return nil; }
    return text;
}
