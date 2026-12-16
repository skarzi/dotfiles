#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <math.h>

// Declared locally so we can message CoreBrightness without linking it.
@protocol KeyboardBrightnessClient
- (NSArray<NSNumber *> *)copyKeyboardBacklightIDs;
- (BOOL)isKeyboardBuiltIn:(unsigned long long)keyboardID;
- (float)brightnessForKeyboard:(unsigned long long)keyboardID;
- (BOOL)setBrightness:(float)brightness
          forKeyboard:(unsigned long long)keyboardID;
- (BOOL)enableAutoBrightness:(BOOL)enable
                 forKeyboard:(unsigned long long)keyboardID;
- (BOOL)isAmbientFeatureAvailableOnKeyboard:(unsigned long long)keyboardID;
- (BOOL)isAutoBrightnessEnabledForKeyboard:(unsigned long long)keyboardID;
@end

static NSString *const kDyldHint =
    @"Re-discover with:\n"
    @"  dyld_info -exports /System/Library/PrivateFrameworks/"
    @"CoreBrightness.framework/CoreBrightness | grep -i keyboard";

static void fail(NSString *message) {
  fprintf(stderr, "keyboard_light: %s\n", message.UTF8String);
  exit(1);
}

static void requireSelectors(id brightnessClient) {
  for (NSString *selectorName in @[
         @"copyKeyboardBacklightIDs",
         @"isKeyboardBuiltIn:",
         @"brightnessForKeyboard:",
         @"setBrightness:forKeyboard:",
         @"enableAutoBrightness:forKeyboard:",
       ]) {
    if (![brightnessClient
            respondsToSelector:NSSelectorFromString(selectorName)]) {
      fail([NSString
          stringWithFormat:@"KeyboardBrightnessClient is missing %@. %@",
                           selectorName, kDyldHint]);
    }
  }
}

static float parseBrightness(const char *brightnessArgument) {
  char *parseEnd = NULL;
  float brightness = strtof(brightnessArgument, &parseEnd);
  if (parseEnd == brightnessArgument || *parseEnd != '\0' ||
      !isfinite(brightness) || brightness < 0.0f || brightness > 1.0f) {
    fail(@"usage: keyboard_light set <0.0-1.0>");
  }
  return brightness;
}

static unsigned long long selectKeyboard(id<KeyboardBrightnessClient> client,
                                         const char *requestedID) {
  NSArray<NSNumber *> *keyboardIDs = [client copyKeyboardBacklightIDs];
  if (keyboardIDs.count == 0) {
    fail(@"no keyboard backlight found");
  }
  if (requestedID != NULL) {
    NSString *expectedID = @(requestedID);
    for (NSNumber *keyboardIDNumber in keyboardIDs) {
      unsigned long long keyboardID = keyboardIDNumber.unsignedLongLongValue;
      if ([[@(keyboardID) stringValue] isEqualToString:expectedID]) {
        return keyboardID;
      }
    }
    fail(@"the saved keyboard is unavailable");
  }
  for (NSNumber *keyboardIDNumber in keyboardIDs) {
    unsigned long long keyboardID = keyboardIDNumber.unsignedLongLongValue;
    if ([client isKeyboardBuiltIn:keyboardID]) {
      return keyboardID;
    }
  }
  return keyboardIDs[0].unsignedLongLongValue;
}

static BOOL hasKeyboardMethodSignature(id client, SEL selector,
                                       const char *returnType,
                                       const char *valueType) {
  NSMethodSignature *signature = [client methodSignatureForSelector:selector];
  NSUInteger argumentCount = valueType == NULL ? 3 : 4;
  return signature.numberOfArguments == argumentCount &&
         strcmp(signature.methodReturnType, returnType) == 0 &&
         strcmp([signature getArgumentTypeAtIndex:argumentCount - 1],
                @encode(unsigned long long)) == 0 &&
         (valueType == NULL ||
          strcmp([signature getArgumentTypeAtIndex:2], valueType) == 0);
}

static BOOL readBedtimeAutoBrightness(id<KeyboardBrightnessClient> client,
                                      unsigned long long keyboardID) {
  BOOL isEnabled = [client isAutoBrightnessEnabledForKeyboard:keyboardID];
  if (![client isAmbientFeatureAvailableOnKeyboard:keyboardID]) {
    fail(@"keyboard automatic brightness cannot be restored");
  }
  return isEnabled;
}

static void setBedtimeAutoBrightness(id<KeyboardBrightnessClient> client,
                                     unsigned long long keyboardID,
                                     BOOL isEnabled) {
  if (readBedtimeAutoBrightness(client, keyboardID) == isEnabled) {
    return;
  }
  if (![client enableAutoBrightness:isEnabled forKeyboard:keyboardID] ||
      readBedtimeAutoBrightness(client, keyboardID) != isEnabled) {
    fail(@"could not confirm the automatic brightness change");
  }
}

static void runBedtimeCommand(id clientObject, unsigned long long keyboardID,
                              int argc, const char *argv[]) {
  id<KeyboardBrightnessClient> client = clientObject;
  if (!hasKeyboardMethodSignature(clientObject,
                                  @selector(brightnessForKeyboard:),
                                  @encode(float), NULL) ||
      !hasKeyboardMethodSignature(clientObject,
                                  @selector(setBrightness:forKeyboard:),
                                  @encode(BOOL), @encode(float)) ||
      !hasKeyboardMethodSignature(
          clientObject, @selector(isAmbientFeatureAvailableOnKeyboard:),
          @encode(BOOL), NULL) ||
      !hasKeyboardMethodSignature(
          clientObject, @selector(isAutoBrightnessEnabledForKeyboard:),
          @encode(BOOL), NULL) ||
      !hasKeyboardMethodSignature(clientObject,
                                  @selector(enableAutoBrightness:forKeyboard:),
                                  @encode(BOOL), @encode(BOOL))) {
    fail(@"keyboard automatic brightness cannot be restored");
  }

  NSString *action = argc > 2 ? @(argv[2]) : nil;
  if ([action isEqualToString:@"get"] && (argc == 3 || argc == 4)) {
    float brightness = [client brightnessForKeyboard:keyboardID];
    const char *mode =
        readBedtimeAutoBrightness(client, keyboardID) ? "enabled" : "disabled";
    printf("%.4f %s %llu\n", brightness, mode, keyboardID);
    return;
  }
  if ([action isEqualToString:@"set"] && argc == 5) {
    float brightness = parseBrightness(argv[4]);
    setBedtimeAutoBrightness(client, keyboardID, NO);
    if (![client setBrightness:brightness forKeyboard:keyboardID]) {
      fail(@"CoreBrightness refused the change");
    }
    return;
  }
  if ([action isEqualToString:@"auto"] && argc == 5) {
    NSString *mode = @(argv[4]);
    BOOL isEnabled = [mode isEqualToString:@"enabled"];
    if (isEnabled || [mode isEqualToString:@"disabled"]) {
      setBedtimeAutoBrightness(client, keyboardID, isEnabled);
      return;
    }
  }
  fail(@"expected bedtime {get [id]|set <id> <level>|auto <id> <mode>}");
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    if (dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/"
               "CoreBrightness",
               RTLD_NOW) == NULL) {
      fail(@"failed to load CoreBrightness.framework");
    }

    Class clientClass = NSClassFromString(@"KeyboardBrightnessClient");
    if (clientClass == Nil) {
      fail([@"KeyboardBrightnessClient not found. "
          stringByAppendingString:kDyldHint]);
    }

    id brightnessClientObject = [[clientClass alloc] init];
    requireSelectors(brightnessClientObject);
    id<KeyboardBrightnessClient> brightnessClient = brightnessClientObject;
    NSString *subcommand = argc > 1 ? @(argv[1]) : nil;
    BOOL isBedtime = [subcommand isEqualToString:@"bedtime"];
    unsigned long long keyboardID = selectKeyboard(
        brightnessClient, isBedtime && argc > 3 ? argv[3] : NULL);
    if ([subcommand isEqualToString:@"get"]) {
      printf("%.4f\n", [brightnessClient brightnessForKeyboard:keyboardID]);
      return 0;
    }

    if ([subcommand isEqualToString:@"set"] && argc > 2) {
      float brightness = parseBrightness(argv[2]);
      if (![brightnessClient enableAutoBrightness:NO forKeyboard:keyboardID] ||
          ![brightnessClient setBrightness:brightness forKeyboard:keyboardID]) {
        fail(@"CoreBrightness refused the change");
      }
      return 0;
    }

    if (isBedtime) {
      runBedtimeCommand(brightnessClientObject, keyboardID, argc, argv);
      return 0;
    }

    fail(@"usage: keyboard_light [get|set <0.0-1.0>]");
  }
}
