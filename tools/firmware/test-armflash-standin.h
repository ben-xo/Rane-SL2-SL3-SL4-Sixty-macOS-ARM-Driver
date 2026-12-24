// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * A stand-in for <IOUSBHost/IOUSBHost.h>, for the ARM-family flasher's stand-in test, shared by sl4flash and
 * sixtyflash (tools/firmware/test-<flasher>-standin.sh), which copies it into a framework folder of its own
 * (IOUSBHost.framework/Headers/IOUSBHost.h) and puts that first on the framework search path when it builds the flasher.
 * It declares only what tools/firmware/armflash.inc.m uses of IOUSBHost, under class names of its own, and
 * test-armflash-standin.inc.m implements it: the build doesn't link IOUSBHost, so the flasher's updater code, which
 * opens a box in its firmware updater directly, reaches the stand-in box and no device.
 */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/AppleUSBDefinitions.h>
#import <IOKit/usb/IOUSBHostFamilyDefinitions.h>

typedef NS_OPTIONS(NSUInteger, IOUSBHostObjectInitOptions) { IOUSBHostObjectInitOptionsNone = 0 };
typedef void (^IOUSBHostCompletionHandler)(IOReturn status, NSUInteger bytesTransferred);
typedef void (^IOUSBHostInterestHandler)(id hostObject, uint32_t messageType, void *messageArgument);

#define IOUSBHostDevice    StandInUSBHostDevice
#define IOUSBHostInterface StandInUSBHostInterface
#define IOUSBHostPipe      StandInUSBHostPipe

@interface StandInUSBHostPipe : NSObject
- (BOOL)clearStallWithError:(NSError **)error;
- (BOOL)abortWithError:(NSError **)error;
- (BOOL)sendIORequestWithData:(NSMutableData *)data bytesTransferred:(NSUInteger *)sent
            completionTimeout:(NSTimeInterval)timeout error:(NSError **)error;
- (BOOL)enqueueIORequestWithData:(NSMutableData *)data completionTimeout:(NSTimeInterval)timeout
                           error:(NSError **)error completionHandler:(IOUSBHostCompletionHandler)handler;
@end

@interface StandInUSBHostDevice : NSObject
- (instancetype)initWithIOService:(io_service_t)service options:(IOUSBHostObjectInitOptions)options
                            queue:(dispatch_queue_t)queue error:(NSError **)error
                  interestHandler:(IOUSBHostInterestHandler)handler;
@property (readonly) io_service_t ioService;
@property (readonly) const IOUSBConfigurationDescriptor *configurationDescriptor;
- (BOOL)configureWithValue:(NSUInteger)value matchInterfaces:(BOOL)match error:(NSError **)error;
- (void)destroy;
@end

@interface StandInUSBHostInterface : NSObject
- (instancetype)initWithIOService:(io_service_t)service options:(IOUSBHostObjectInitOptions)options
                            queue:(dispatch_queue_t)queue error:(NSError **)error
                  interestHandler:(IOUSBHostInterestHandler)handler;
@property (readonly) const IOUSBConfigurationDescriptor *configurationDescriptor;
@property (readonly) const IOUSBInterfaceDescriptor *interfaceDescriptor;
- (StandInUSBHostPipe *)copyPipeWithAddress:(NSUInteger)address error:(NSError **)error;
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)capacity error:(NSError **)error;
- (void)destroy;
@end

const IOUSBEndpointDescriptor *IOUSBGetNextEndpointDescriptor(const IOUSBConfigurationDescriptor *cfg,
    const IOUSBInterfaceDescriptor *ifd, const IOUSBDescriptorHeader *current);
uint8_t IOUSBGetEndpointDirection(const IOUSBEndpointDescriptor *descriptor);
uint8_t IOUSBGetEndpointType(const IOUSBEndpointDescriptor *descriptor);
