# IOHIDManagerSaveToPropertyDomain

Used to write out the current properties to a specific domain.

## Declaration

```Mac Catalyst
void IOHIDManagerSaveToPropertyDomain(IOHIDManagerRef manager, CFStringRef applicationID, CFStringRef userName, CFStringRef hostName, IOOptionBits options);
```

## Parameters

- **`manager`**: Reference to an IOHIDManager.
- **`applicationID`**: Reference to a CFPreferences applicationID.
- **`userName`**: Reference to a CFPreferences userName.
- **`hostName`**: Reference to a CFPreferences hostName.
- **`options`**: Reserved for future use.


## Discussion

Using this function will cause the persistent properties to be saved out replacing any properties that already existed in the specified domain. All arguments must be non-NULL except options.

## See Also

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
- [IOHIDManagerScheduleWithRunLoop](https://developer.apple.com/documentation/iokit/1438409-iohidmanagerschedulewithrunloop) – Schedules HID manager with run loop.
- [IOHIDManagerSetDeviceMatching](https://developer.apple.com/documentation/iokit/1438371-iohidmanagersetdevicematching) – Sets matching criteria for device enumeration.
- [IOHIDManagerSetDeviceMatchingMultiple](https://developer.apple.com/documentation/iokit/1438387-iohidmanagersetdevicematchingmul) – Sets multiple matching criteria for device enumeration.
- [IOHIDManagerSetInputValueMatching](https://developer.apple.com/documentation/iokit/1438389-iohidmanagersetinputvaluematchin) – Sets matching criteria for input values received via IOHIDManagerRegisterInputValueCallback.
- [IOHIDManagerSetInputValueMatchingMultiple](https://developer.apple.com/documentation/iokit/1438379-iohidmanagersetinputvaluematchin) – Sets multiple matching criteria for input values received via IOHIDManagerRegisterInputValueCallback.
- [IOHIDManagerSetProperty](https://developer.apple.com/documentation/iokit/1438401-iohidmanagersetproperty) – Sets a property for an IOHIDManager.
- [IOHIDManagerUnscheduleFromRunLoop](https://developer.apple.com/documentation/iokit/1438378-iohidmanagerunschedulefromrunloo) – Unschedules HID manager with run loop.
