// PhoneAgent:提取 .docx(Word 文档)里的文字
// .docx 本质是个 zip 包,里面 word/document.xml 装着正文。zip 读取逻辑在 zipread.m 里(docx/xlsx 共用),
// 这里只负责把 word/document.xml 的 XML 结构解析成普通文字。
#import "pa_internal.h"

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
    NSData *xml = paZipReadEntry(docxData, @"word/document.xml", &zipErr);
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
