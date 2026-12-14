#import "SurfaceApplePlugin.h"

#if TARGET_OS_IOS
#import <AVFoundation/AVFoundation.h>

@interface SurfaceCodeScanner : UIViewController <AVCaptureMetadataOutputObjectsDelegate>
@property(nonatomic, strong) AVCaptureSession *session;
@property(nonatomic, strong) AVCaptureVideoPreviewLayer *preview;
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, copy) SurfaceCompletion completion;
@end

@implementation SurfaceCodeScanner
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.preview = [AVCaptureVideoPreviewLayer layerWithSession:self.session];
    self.preview.videoGravity = AVLayerVideoGravityResizeAspectFill;
    [self.view.layer addSublayer:self.preview];
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.configuration = [UIButtonConfiguration filledButtonConfiguration];
    [cancel setTitle:@"Cancel" forState:UIControlStateNormal];
    [cancel addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];
    cancel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:cancel];
    [NSLayoutConstraint activateConstraints:@[
        [cancel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [cancel.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-24]
    ]];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.preview.frame = self.view.bounds;
    UIInterfaceOrientation orientation = self.view.window.windowScene.interfaceOrientation;
    CGFloat angle = orientation == UIInterfaceOrientationLandscapeRight ? 0 :
        orientation == UIInterfaceOrientationLandscapeLeft ? 180 :
        orientation == UIInterfaceOrientationPortraitUpsideDown ? 270 : 90;
    if ([self.preview.connection isVideoRotationAngleSupported:angle])
        self.preview.connection.videoRotationAngle = angle;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    AVCaptureSession *session = self.session;
    dispatch_async(self.queue, ^{
        [session startRunning];
        if (!session.running) dispatch_async(dispatch_get_main_queue(), ^{
            [self finish:nil error:@"Cannot start camera"];
        });
    });
}

- (void)finish:(NSString *)code error:(NSString *)error {
    SurfaceCompletion complete = self.completion;
    if (!complete) return;
    self.completion = nil;
    AVCaptureSession *session = self.session;
    dispatch_async(self.queue, ^{ [session stopRunning]; });
    [self dismissViewControllerAnimated:YES completion:^{ complete(code, error); }];
}

- (void)cancel { [self finish:nil error:nil]; }

- (void)captureOutput:(AVCaptureOutput *)output didOutputMetadataObjects:(NSArray<AVMetadataObject *> *)objects
        fromConnection:(AVCaptureConnection *)connection {
    for (AVMetadataObject *object in objects) {
        if (![object isKindOfClass:AVMetadataMachineReadableCodeObject.class]) continue;
        NSString *text = ((AVMetadataMachineReadableCodeObject *)object).stringValue;
        if (text.length) { [self finish:text error:nil]; return; }
    }
}
@end

static void presentScanner(BOOL barcodes, SurfaceCompletion done) {
    UIViewController *host = surface_apple_presenter();
    if (!host) { done(nil, @"Camera presenter unavailable"); return; }
    AVCaptureDevice *device = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    NSError *error = nil;
    AVCaptureDeviceInput *input = device ? [AVCaptureDeviceInput deviceInputWithDevice:device error:&error] : nil;
    if (!input) { done(nil, error.localizedDescription ?: @"Camera unavailable"); return; }
    AVCaptureSession *session = [AVCaptureSession new];
    AVCaptureMetadataOutput *output = [AVCaptureMetadataOutput new];
    if (![session canAddInput:input]) { done(nil, @"Camera input unavailable"); return; }
    [session addInput:input];
    if (![session canAddOutput:output]) { done(nil, @"Code scanning unavailable"); return; }
    [session addOutput:output];
    NSMutableArray *types = [NSMutableArray arrayWithObject:AVMetadataObjectTypeQRCode];
    if (barcodes) [types addObjectsFromArray:@[AVMetadataObjectTypeEAN8Code, AVMetadataObjectTypeEAN13Code,
        AVMetadataObjectTypeCode128Code, AVMetadataObjectTypeCode39Code, AVMetadataObjectTypeUPCECode,
        AVMetadataObjectTypePDF417Code, AVMetadataObjectTypeDataMatrixCode, AVMetadataObjectTypeAztecCode]];
    [types filterUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", output.availableMetadataObjectTypes]];
    if (!types.count) { done(nil, @"No supported code types"); return; }
    SurfaceCodeScanner *scanner = [SurfaceCodeScanner new];
    scanner.session = session;
    scanner.completion = done;
    scanner.queue = dispatch_queue_create("dev.surfacephp.scanner", DISPATCH_QUEUE_SERIAL);
    scanner.modalPresentationStyle = UIModalPresentationFullScreen;
    [output setMetadataObjectsDelegate:scanner queue:dispatch_get_main_queue()];
    output.metadataObjectTypes = types;
    [host presentViewController:scanner animated:YES completion:nil];
}
#endif

SURFACE_APPLE_PLUGIN(qr_scanner, ^(NSString *op, NSDictionary *args, SurfaceCompletion done) {
#if TARGET_OS_IOS
    if (![op isEqualToString:@"scan"] || ![args[@"includeBarcodes"] isKindOfClass:NSNumber.class]) {
        done(nil, @"Invalid scan request"); return;
    }
    if (![NSBundle.mainBundle objectForInfoDictionaryKey:@"NSCameraUsageDescription"]) {
        done(nil, @"NSCameraUsageDescription is required"); return;
    }
    if (![AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo]) {
        done(nil, @"Scanning requires a device with a camera."); return;
    }
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (granted) presentScanner([args[@"includeBarcodes"] boolValue], done);
            else done(nil, @"Camera permission denied");
        });
    }];
#else
    done(nil, @"QR scanning is unavailable on this platform");
#endif
})
