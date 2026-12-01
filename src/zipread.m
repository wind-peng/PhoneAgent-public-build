// PhoneAgent:最小化的 ZIP 包读取(公共工具,docx.m 和 xlsx.m 都用它)
// .docx / .xlsx 本质上都是 zip 包,这里自己实现"按文件名取出某个条目的原始字节"和"列出所有条目名",
// 配合系统自带的 zlib(libz)做 DEFLATE 解压,不需要引入任何第三方库。
#import "pa_internal.h"
#import <zlib.h>

static uint16_t pzRd16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t pzRd32(const uint8_t *p) { return (uint32_t)(p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24)); }

// 裸 DEFLATE 解压(zip 内部的压缩数据不带 zlib/gzip 头,windowBits 传负数表示裸格式)
static NSData *pzInflateRaw(const uint8_t *src, uint32_t srcLen, uint32_t hintSize, NSString **err) {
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
        if (ret == Z_BUF_ERROR && strm.avail_in == 0) break;
    } while (ret != Z_STREAM_END);
    inflateEnd(&strm);
    return out;
}

// 定位 ZIP 的"目录结尾记录"(EOCD),返回它在文件里的字节位置;找不到返回 -1
static NSInteger pzFindEOCD(NSData *zip) {
    if (zip.length < 22) return -1;
    const uint8_t *base = zip.bytes;
    NSInteger len = (NSInteger)zip.length;
    NSInteger searchStart = MAX((NSInteger)0, len - 66000);
    for (NSInteger i = len - 22; i >= searchStart; i--)
        if (base[i] == 0x50 && base[i + 1] == 0x4B && base[i + 2] == 0x05 && base[i + 3] == 0x06) return i;
    return -1;
}

// 列出 zip 里所有条目名(文件路径),比如 ["word/document.xml", "xl/worksheets/sheet1.xml", ...]
NSArray<NSString *> *paZipListEntries(NSData *zip, NSString **err) {
    NSInteger eocd = pzFindEOCD(zip);
    if (eocd < 0) { if (err) *err = @"找不到 ZIP 目录(文件可能已损坏或不是压缩包)"; return nil; }
    const uint8_t *base = zip.bytes;
    NSInteger len = (NSInteger)zip.length;
    uint16_t totalEntries = pzRd16(base + eocd + 10);
    uint32_t cdOffset = pzRd32(base + eocd + 16);
    if ((NSInteger)cdOffset >= len) { if (err) *err = @"ZIP 目录偏移无效"; return nil; }
    NSMutableArray *names = [NSMutableArray array];
    NSInteger pos = (NSInteger)cdOffset;
    for (int e = 0; e < totalEntries; e++) {
        if (pos + 46 > len) break;
        if (!(base[pos] == 0x50 && base[pos + 1] == 0x4B && base[pos + 2] == 0x01 && base[pos + 3] == 0x02)) break;
        uint16_t nameLen = pzRd16(base + pos + 28);
        uint16_t extraLen = pzRd16(base + pos + 30);
        uint16_t commentLen = pzRd16(base + pos + 32);
        if (pos + 46 + nameLen > len) break;
        NSString *name = [[NSString alloc] initWithBytes:base + pos + 46 length:nameLen encoding:NSUTF8StringEncoding];
        if (name) [names addObject:name];
        pos += 46 + nameLen + extraLen + commentLen;
    }
    return names;
}

// 在 zip 里找到某个条目(比如 xl/sharedStrings.xml),解出它的原始字节。
// 先在中心目录里按名字找到对应项,再按它记录的偏移量去读本地文件头和压缩数据。
NSData *paZipReadEntry(NSData *zip, NSString *entryName, NSString **err) {
    NSInteger eocd = pzFindEOCD(zip);
    if (eocd < 0) { if (err) *err = @"找不到 ZIP 目录(文件可能已损坏或不是压缩包)"; return nil; }
    const uint8_t *base = zip.bytes;
    NSInteger len = (NSInteger)zip.length;
    uint16_t totalEntries = pzRd16(base + eocd + 10);
    uint32_t cdOffset = pzRd32(base + eocd + 16);
    if ((NSInteger)cdOffset >= len) { if (err) *err = @"ZIP 目录偏移无效"; return nil; }

    NSInteger pos = (NSInteger)cdOffset;
    uint32_t foundLocalOffset = 0, foundCompSize = 0, foundUncompSize = 0; uint16_t foundMethod = 0, foundFlags = 0;
    BOOL found = NO;
    for (int e = 0; e < totalEntries; e++) {
        if (pos + 46 > len) break;
        if (!(base[pos] == 0x50 && base[pos + 1] == 0x4B && base[pos + 2] == 0x01 && base[pos + 3] == 0x02)) break;
        uint16_t flags = pzRd16(base + pos + 8);
        uint16_t method = pzRd16(base + pos + 10);
        uint32_t compSize = pzRd32(base + pos + 20);
        uint32_t uncompSize = pzRd32(base + pos + 24);
        uint16_t nameLen = pzRd16(base + pos + 28);
        uint16_t extraLen = pzRd16(base + pos + 30);
        uint16_t commentLen = pzRd16(base + pos + 32);
        uint32_t localOffset = pzRd32(base + pos + 42);
        if (pos + 46 + nameLen > len) break;
        NSString *name = [[NSString alloc] initWithBytes:base + pos + 46 length:nameLen encoding:NSUTF8StringEncoding];
        if ([name isEqualToString:entryName]) {
            found = YES; foundLocalOffset = localOffset; foundMethod = method;
            foundCompSize = compSize; foundUncompSize = uncompSize; foundFlags = flags;
            break;
        }
        pos += 46 + nameLen + extraLen + commentLen;
    }
    if (!found) { if (err) *err = [NSString stringWithFormat:@"压缩包里没有 %@", entryName]; return nil; }
    if (foundFlags & 0x1) { if (err) *err = @"文档已加密,无法读取"; return nil; }

    NSInteger lp = (NSInteger)foundLocalOffset;
    if (lp + 30 > len) { if (err) *err = @"本地文件头越界"; return nil; }
    if (!(base[lp] == 0x50 && base[lp + 1] == 0x4B && base[lp + 2] == 0x03 && base[lp + 3] == 0x04)) {
        if (err) *err = @"本地文件头签名不对"; return nil;
    }
    uint16_t lNameLen = pzRd16(base + lp + 26);
    uint16_t lExtraLen = pzRd16(base + lp + 28);
    NSInteger dataStart = lp + 30 + lNameLen + lExtraLen;
    if (dataStart < 0 || dataStart + (NSInteger)foundCompSize > len) { if (err) *err = @"数据越界"; return nil; }

    if (foundMethod == 0) return [NSData dataWithBytes:base + dataStart length:foundCompSize];
    if (foundMethod == 8) return pzInflateRaw(base + dataStart, foundCompSize, foundUncompSize, err);
    if (err) *err = [NSString stringWithFormat:@"不支持的压缩方式(%d)", foundMethod];
    return nil;
}
