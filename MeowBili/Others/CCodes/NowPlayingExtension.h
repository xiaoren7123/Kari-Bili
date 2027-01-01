//
//
//  NowPlayingExtension.h
//  DarockBili
//
//  Created by memz233 on 2024/2/14.
//
//===----------------------------------------------------------------------===//
//
// This source file is part of the KariBili open source project
//
//  Copyright (c) 2024 Darock Studio and the KariBili project authors
// Licensed under GNU General Public License v3
//
// See https://darock.top/LICENSE.txt for license information
//
//===----------------------------------------------------------------------===//

#ifndef NowPlayingExtension_h
#define NowPlayingExtension_h

@interface NowPlayingExtension : NSObject

+(void) setPlayingInfoTitle: (NSString *) title artist: (NSString *) artist artwork: (UIImage *) artwork;

@end

#endif /* NowPlayingExtension_h */
