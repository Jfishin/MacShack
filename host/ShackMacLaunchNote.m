#import "ShackMacLaunchNote.h"

int ShackGameFrameCap(NSString *name, BOOL translate);        // ShackLoader.h
double ShackGameRenderScale(NSString *name, BOOL translate);  // ShackLoader.h
NSArray<NSString *> *ShackAutoConfigKnownArgs(NSString *app); // AutoConfig.swift: the known launch arguments for the game

NSArray<NSString *> *ShackMacGameArguments(NSArray<NSString *> *arguments, NSDictionary<NSString *, NSString *> *environment,
                                           NSDictionary<NSString *, NSString *> **vars) {
    NSMutableArray<NSString *> *gameArgs = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *all = [environment mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *a in arguments) {
        NSRange eq = [a rangeOfString:@"="];
        NSString *key = eq.location != NSNotFound ? [a substringToIndex:eq.location] : nil;
        if ([key isEqualToString:@"MTL_HUD_ENABLED"] || [key hasPrefix:@"SHACK_"]) all[key] = [a substringFromIndex:NSMaxRange(eq)];
        else [gameArgs addObject:a];
    }
    *vars = all;
    return gameArgs;
}

NSMutableDictionary *ShackMacLaunchNote(NSString *app, NSString *code, NSString *group, NSArray<NSString *> *args,
                                        NSDictionary<NSString *, NSString *> *vars, BOOL translate, BOOL jit,
                                        NSString *(^map)(NSString *value)) {
    NSString *name = app.lastPathComponent.stringByDeletingPathExtension;
    NSMutableArray<NSString *> *mapped = [NSMutableArray array];
    for (NSString *a in args) [mapped addObject:map ? map(a) : a];
    NSMutableDictionary<NSString *, NSString *> *env = [NSMutableDictionary dictionary];
    for (NSString *key in vars)
        if ([key hasPrefix:@"SHACK_"] && [vars[key] isKindOfClass:NSString.class]) env[key] = map ? map(vars[key]) : vars[key];
    // MacShack's options for that run, over the game tile's: `SHACK_FPS=40 SHACK_SCALE=1.5 SHACK_RES=1280x720` (frame
    // cap, 0 = uncapped; render scale; a forced resolution, letterboxed).
    NSString *fps = vars[@"SHACK_FPS"], *scale = vars[@"SHACK_SCALE"];
    NSString *res = vars[@"SHACK_RES"] ?: [NSUserDefaults.standardUserDefaults stringForKey:[@"displaySize." stringByAppendingString:name]] ?: @"";
    return [@{@"app": app, @"code": code, @"logs": [group stringByAppendingPathComponent:@"Logs"], @"args": mapped,
        @"translate": @(translate), @"requiresJIT": @(jit || translate), @"fpsCap": @(fps.length ? fps.intValue : ShackGameFrameCap(name, translate)),
        @"renderScale": @(scale.doubleValue > 0 ? scale.doubleValue : ShackGameRenderScale(name, translate)), @"displaySize": res,
        @"metalHUD": @([NSUserDefaults.standardUserDefaults boolForKey:@"metalHUD"]), @"swapMB": @0, @"env": env,
        @"fixArgs": ShackAutoConfigKnownArgs(app) ?: @[]} mutableCopy];
}

NSMutableDictionary *ShackHeroicMacLaunchNote(NSDictionary *request, NSString *app, NSString *code, NSString *group,
                                              BOOL translate, BOOL jit, BOOL *hud) {
    NSMutableArray<NSString *> *arguments = [NSMutableArray array];
    for (id a in [request[@"args"] isKindOfClass:NSArray.class] ? request[@"args"] : @[]) if ([a isKindOfClass:NSString.class]) [arguments addObject:a];
    NSMutableDictionary<NSString *, NSString *> *environment = [NSMutableDictionary dictionary];
    NSDictionary *given = [request[@"env"] isKindOfClass:NSDictionary.class] ? request[@"env"] : @{};
    for (id key in given) if ([key isKindOfClass:NSString.class] && [given[key] isKindOfClass:NSString.class]) environment[key] = given[key];
    NSDictionary<NSString *, NSString *> *vars;
    NSArray<NSString *> *args = ShackMacGameArguments(arguments, environment, &vars);
    *hud = [vars[@"MTL_HUD_ENABLED"] isEqual:@"1"];
    return ShackMacLaunchNote(app, code, group, args, vars, translate, jit, nil);
}
