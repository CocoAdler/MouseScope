# IOHIDManager.h



## Overview

IOHIDManager defines an Human Interface Device (HID) management object. It provides global interaction with managed HID devices such as discovery/removal and receiving input events. IOHIDManager is also a CFType object and as such conforms to all the conventions expected such object.

This documentation assumes that you have a basic understanding of the material contained in [Introduction to Accessing Hardware From Applications](https://developer.apple.com/library/archive/documentation/DeviceDrivers/Conceptual/AccessingHardware/AH_Intro/AH_Intro.html#//apple_ref/doc/uid/TP40002714).

All of the information described in this document is contained in the header file `IOHIDManager.h` found at `/System/Library/Frameworks/IOKit.framework/Headers/hid/IOHIDManager.h`.

### Included Headers

- <IOKit/IOTypes.h>
- <IOKit/IOReturn.h>
- <IOKit/hid/IOHIDLib.h>
- <CoreFoundation/CoreFoundation.h>

## Topics

### Miscellaneous

- [IOHIDManagerClose](https://developer.apple.com/documentation/iokit/1438405-iohidmanagerclose) – Closes the IOHIDManager.
- [IOHIDManagerCopyDevices](https://developer.apple.com/documentation/iokit/1438391-iohidmanagercopydevices) – Obtains currently enumerated devices.
- [IOHIDManagerCreate](https://developer.apple.com/documentation/iokit/1438383-iohidmanagercreate) – Creates an IOHIDManager object.
- [IOHIDManagerGetProperty](https://developer.apple.com/documentation/iokit/1438403-iohidmanagergetproperty) – Obtains a property of an IOHIDManager.
- [IOHIDManagerGetTypeID](https://developer.apple.com/documentation/iokit/1438375-iohidmanagergettypeid) – Returns the type identifier of all IOHIDManager instances.
- [IOHIDManagerOpen](https://developer.apple.com/documentation/iokit/1438369-iohidmanageropen) – Opens the IOHIDManager.
- [IOHIDManagerRegisterDeviceMatchingCallback](https://developer.apple.com/documentation/iokit/1438399-iohidmanagerregisterdevicematchi) – Registers a callback to be used a device is enumerated.
- [IOHIDManagerRegisterDeviceRemovalCallback](https://developer.apple.com/documentation/iokit/1438376-iohidmanagerregisterdeviceremova) – Registers a callback to be used when any enumerated device is removed.
- [IOHIDManagerRegisterInputReportCallback](https://developer.apple.com/documentation/iokit/1438397-iohidmanagerregisterinputreportc) – Registers a callback to be used when an input report is issued by any enumerated device.
- [IOHIDManagerRegisterInputValueCallback](https://developer.apple.com/documentation/iokit/1438367-iohidmanagerregisterinputvalueca) – Registers a callback to be used when an input value is issued by any enumerated device.
- [IOHIDManagerSaveToPropertyDomain](https://developer.apple.com/documentation/iokit/1438395-iohidmanagersavetopropertydomain) – Used to write out the current properties to a specific domain.
- [IOHIDManagerScheduleWithRunLoop](https://developer.apple.com/documentation/iokit/1438409-iohidmanagerschedulewithrunloop) – Schedules HID manager with run loop.
- [IOHIDManagerSetDeviceMatching](https://developer.apple.com/documentation/iokit/1438371-iohidmanagersetdevicematching) – Sets matching criteria for device enumeration.
- [IOHIDManagerSetDeviceMatchingMultiple](https://developer.apple.com/documentation/iokit/1438387-iohidmanagersetdevicematchingmul) – Sets multiple matching criteria for device enumeration.
- [IOHIDManagerSetInputValueMatching](https://developer.apple.com/documentation/iokit/1438389-iohidmanagersetinputvaluematchin) – Sets matching criteria for input values received via IOHIDManagerRegisterInputValueCallback.
- [IOHIDManagerSetInputValueMatchingMultiple](https://developer.apple.com/documentation/iokit/1438379-iohidmanagersetinputvaluematchin) – Sets multiple matching criteria for input values received via IOHIDManagerRegisterInputValueCallback.
- [IOHIDManagerSetProperty](https://developer.apple.com/documentation/iokit/1438401-iohidmanagersetproperty) – Sets a property for an IOHIDManager.
- [IOHIDManagerUnscheduleFromRunLoop](https://developer.apple.com/documentation/iokit/1438378-iohidmanagerunschedulefromrunloo) – Unschedules HID manager with run loop.

### Data Types

- [IOHIDManagerOptions](https://developer.apple.com/documentation/iokit/iohidmanageroptions) – Various options that can be supplied to IOHIDManager functions.
- [IOHIDManagerRef](https://developer.apple.com/documentation/iokit/iohidmanagerref) – This is the type of a reference to the IOHIDManager.
