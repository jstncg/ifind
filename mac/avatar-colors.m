// Prints what Messages draws for a contact with no photo, as JSON: {"light": {top, bottom, nobody, company}, "dark": {...}}.
// Two colors for the circle behind initials, and the pictures for an unknown number and for a company.
// Messages is a UIKit app and asks the iOS side of Contacts for these circles. An AppKit app cannot load that side, so
// this small UIKit helper asks the same renderer and reads the pixels. Private API: iFind has the values of macOS 26 to fall back on.
#import <UIKit/UIKit.h>
#import <Contacts/Contacts.h>
#import <objc/message.h>
#import <dlfcn.h>

static NSString *pixel(CGImageRef image, size_t x, size_t y) {
    uint8_t p[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(c, CGRectMake(-(CGFloat)x, -(CGFloat)(CGImageGetHeight(image) - 1 - y), CGImageGetWidth(image), CGImageGetHeight(image)), image);
    CGContextRelease(c); CGColorSpaceRelease(space);
    double a = MAX(p[3], 1) / 255.0;
    return [NSString stringWithFormat:@"rgba(%.0f,%.0f,%.0f,%.2f)", p[0] / a, p[1] / a, p[2] / a, a];
}

static NSString *picture(UIImage *image) {
    return [@"url(data:image/png;base64," stringByAppendingFormat:@"%@)", [UIImagePNGRepresentation(image) base64EncodedStringWithOptions:0]];
}

int main(void) { @autoreleasepool {
    dlopen("/System/iOSSupport/System/Library/Frameworks/ContactsUI.framework/ContactsUI", RTLD_NOW);
    Class Renderer = NSClassFromString(@"CNAvatarImageRenderer"), Scope = NSClassFromString(@"CNAvatarImageRenderingScope");
    SEL make = NSSelectorFromString(@"scopeWithPointSize:scale:rightToLeft:style:backgroundStyle:"), draw = NSSelectorFromString(@"avatarImageForContacts:scope:");
    if (![Scope respondsToSelector:make] || ![Renderer instancesRespondToSelector:draw]) return 1;
    id renderer = [Renderer new];
    CNMutableContact *a = [CNMutableContact new], *company = [CNMutableContact new], *nobody = [CNMutableContact new];
    a.givenName = @"A";
    company.organizationName = @"C"; company.contactType = CNContactTypeOrganization;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSUInteger dark = 0; dark < 2; dark++) {
        // 88 points: the largest a pinned chat gets. Shape 0 is the circle, 1 the rounded square of a company.
        UIImage *(^avatar)(CNContact *, NSUInteger) = ^UIImage *(CNContact *who, NSUInteger shape) {
            id scope = ((id (*)(id, SEL, CGSize, double, BOOL, NSUInteger, NSUInteger))objc_msgSend)(Scope, make, CGSizeMake(88, 88), 2, NO, shape, dark);
            return ((id (*)(id, SEL, id, id))objc_msgSend)(renderer, draw, @[who], scope);
        };
        UIImage *one = avatar(a, 0);
        if (CGImageGetHeight(one.CGImage) != 176) return 1;
        out[dark ? @"dark" : @"light"] = @{@"top": pixel(one.CGImage, 88, 2), @"bottom": pixel(one.CGImage, 88, 173),
                                           @"nobody": picture(avatar(nobody, 0)), @"company": picture(avatar(company, 1))};
    }
    [NSFileHandle.fileHandleWithStandardOutput writeData:[NSJSONSerialization dataWithJSONObject:out options:NSJSONWritingSortedKeys error:nil]];
} return 0; }
