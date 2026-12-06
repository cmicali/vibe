//
// AudioTrack's derived display values and the BPM precedence rule.
//
// The metadata is the duck-typed FakeTrackMetadata (Tests/Support).
//

#import <XCTest/XCTest.h>

#import "AudioTrack.h"
#import "NowPlayingController.h"
#import "ArtworkDisplayController.h"
#import <MediaPlayer/MediaPlayer.h>
#import "AudioTrackMetadata.h"
#import "FakeTrackMetadata.h"
#import "NSURL+Hash.h"
#import "VibePlaylistFile.h"

@interface AudioTrackTests : XCTestCase
@end

@implementation AudioTrackTests {
    NSMutableArray<NSDictionary *> *_artRenders;
    NSMutableArray<NSDictionary *> *_artPublications;
    NSURL *_tempDirectory;
}

static AudioTrack *TrackNamed(NSString *filename) {
    NSString *path = [@"/private/tmp/vibe-tests/" stringByAppendingString:filename];
    return [AudioTrack withURL:[NSURL fileURLWithPath:path]];
}

static void Attach(AudioTrack *track, FakeTrackMetadata *fake) {
    [track installMetadataIfUnresolved:(AudioTrackMetadata *)fake];
}

#pragma mark - BPM precedence

- (void)testTaggedTempoBeatsAnalyzedTempo {
    // The cross-directory guarantee: a file's own tag always wins. The BPM
    // label and the bar-aligned skips both read through here.
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *tagged = [FakeTrackMetadata new];
    tagged.bpm = 128.0f;
    Attach(track, tagged);
    track.detectedTempos = @[@90.0f];

    XCTAssertEqual(track.bpm, 128.0f);
}

- (void)testAnalyzedTempoIsUsedWhenTheFileIsUntagged {
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *untagged = [FakeTrackMetadata new];
    untagged.bpm = 0.0f;
    Attach(track, untagged);
    track.detectedTempos = @[@174.0f];

    XCTAssertEqual(track.bpm, 174.0f);
}

- (void)testAnalyzedTempoIsUsedBeforeMetadataArrives {
    AudioTrack *track = TrackNamed(@"song.mp3");
    track.detectedTempos = @[@120.0f];
    XCTAssertEqual(track.bpm, 120.0f);
}

- (void)testTempoIsZeroWhenNeitherSourceKnowsIt {
    XCTAssertEqual(TrackNamed(@"song.mp3").bpm, 0.0f);
}

// The user picked it, so it beats the tag the file carries, as well as the
// analysis it was picked from.
- (void)testAPickedTempoBeatsTheTagAndTheAnalysis {
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *tagged = [FakeTrackMetadata new];
    tagged.bpm = 176.0f;
    Attach(track, tagged);
    track.detectedTempos = @[@176.0f, @88.0f];
    track.chosenBPM = 88.0f;
    XCTAssertEqual(track.bpm, 88.0f);
    track.chosenBPM = 0;
    XCTAssertEqual(track.bpm, 176.0f);
}

#pragma mark - Genre octave

// The analyzed tempo for an untagged file with this genre tag.
static float DetectedForGenre(NSString *genre, float likeliest) {
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *metadata = [FakeTrackMetadata new];
    metadata.genre = genre;
    Attach(track, metadata);
    track.detectedTempos = @[@(likeliest)];
    return track.bpm;
}

- (void)testFastHipHopAndRAndBAreHalvedHoweverTheTagIsWritten {
    for (NSString *genre in @[@"Hip-Hop", @"Hip Hop/Rap", @"Rap & Hip-Hop", @"rap", @"Old School Hip Hop",
                              @"R&B", @"R& B", @"RnB", @"funk-r-and-b", @"R&B/Neo-Soul", @"Soul"]) {
        XCTAssertEqual(DetectedForGenre(genre, 184.0f), 92.0f, @"%@", genre);
    }
}

- (void)testSlowDrumAndBassAndHouseAreDoubled {
    for (NSString *genre in @[@"Drum & Bass", @"Drum'n'Bass", @"drum-and-bass", @"D&B", @"DnB", @"Jungle"]) {
        XCTAssertEqual(DetectedForGenre(genre, 87.0f), 174.0f, @"%@", genre);
    }
    for (NSString *genre in @[@"Deep House", @"tech-house", @"Techno", @"Psy-Trance", @"UK Garage"]) {
        XCTAssertEqual(DetectedForGenre(genre, 64.0f), 128.0f, @"%@", genre);
    }
}

- (void)testATempoInsideItsGenresBoundsIsKept {
    XCTAssertEqual(DetectedForGenre(@"Hip-Hop", 134.0f), 134.0f);
    XCTAssertEqual(DetectedForGenre(@"Drum & Bass", 172.0f), 172.0f);
    XCTAssertEqual(DetectedForGenre(@"House", 124.0f), 124.0f);
}

- (void)testOtherGenresAndLookalikesAreLeftAlone {
    for (NSString *genre in @[@"Trap", @"Pop", @"Other", @"", @"Dubstep", @"Hardcore / Hard Techno", @"Rapture"]) {
        XCTAssertEqual(DetectedForGenre(genre, 184.0f), 184.0f, @"%@", genre);
        XCTAssertEqual(DetectedForGenre(genre, 70.0f), 70.0f, @"%@", genre);
    }
}

- (void)testATaggedTempoIsNeverMoved {
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *tagged = [FakeTrackMetadata new];
    tagged.genre = @"Hip-Hop";
    tagged.bpm = 184.0f;
    Attach(track, tagged);
    XCTAssertEqual(track.bpm, 184.0f);
}

#pragma mark - Key precedence

- (void)testTaggedKeyBeatsAnalyzedKey {
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *tagged = [FakeTrackMetadata new];
    tagged.key = 21; // Am
    Attach(track, tagged);
    track.detectedKey = 0; // C — a valid key, so precedence must not treat it as absent

    XCTAssertEqual(track.key, 21);
}

- (void)testTaggedCMajorIsNotMistakenForUntagged {
    // 0 is C major, the value nil-messaging would fabricate.
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *tagged = [FakeTrackMetadata new];
    tagged.key = 0; // C
    Attach(track, tagged);
    track.detectedKey = 21;

    XCTAssertEqual(track.key, 0);
}

- (void)testAnalyzedKeyIsUsedWhenTheFileIsUntagged {
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *untagged = [FakeTrackMetadata new];
    Attach(track, untagged); // fake inits key to -1
    track.detectedKey = 18; // F#m

    XCTAssertEqual(track.key, 18);
}

- (void)testAnalyzedKeyIsUsedBeforeMetadataArrives {
    AudioTrack *track = TrackNamed(@"song.mp3");
    track.detectedKey = 3; // Eb
    XCTAssertEqual(track.key, 3);
}

- (void)testKeyIsNoneWhenNeitherSourceKnowsIt {
    XCTAssertEqual(TrackNamed(@"song.mp3").key, -1);
}

#pragma mark - Title fallback

- (void)testTitleFallsBackToTheFilenameWithoutItsExtension {
    XCTAssertEqualObjects(TrackNamed(@"My Song.mp3").title, @"My Song");
    XCTAssertEqualObjects(TrackNamed(@"tone.flac").title, @"tone");
}

- (void)testFilenameFallbackIsTrimmed {
    XCTAssertEqualObjects(TrackNamed(@"  Padded  .mp3").title, @"Padded");
}

- (void)testFilenameFallbackKeepsInteriorDots {
    // Only the real extension comes off — "Vol. 2" must survive intact.
    XCTAssertEqualObjects(TrackNamed(@"Best of Vol. 2.mp3").title, @"Best of Vol. 2");
}

- (void)testTaggedTitleBeatsTheFilename {
    AudioTrack *track = TrackNamed(@"01 - track.mp3");
    FakeTrackMetadata *tagged = [FakeTrackMetadata new];
    tagged.title = @"Real Title";
    Attach(track, tagged);

    XCTAssertEqualObjects(track.title, @"Real Title");
}

- (void)testEmptyTaggedTitleFallsBackToTheFilename {
    // A tag present but blank must not blank the row.
    AudioTrack *track = TrackNamed(@"01 - track.mp3");
    FakeTrackMetadata *blank = [FakeTrackMetadata new];
    blank.title = @"";
    Attach(track, blank);

    XCTAssertEqualObjects(track.title, @"01 - track");
}

#pragma mark - Artist

- (void)testArtistIsEmptyRatherThanNilWhenUnknown {
    XCTAssertEqualObjects(TrackNamed(@"song.mp3").artist, @"");
}

- (void)testArtistComesFromMetadata {
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *tagged = [FakeTrackMetadata new];
    tagged.artist = @"Art Tester";
    Attach(track, tagged);

    XCTAssertEqualObjects(track.artist, @"Art Tester");
}

#pragma mark - hasArtistAndTitle

- (void)testHasArtistAndTitleRequiresBothFromMetadata {
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *both = [FakeTrackMetadata new];
    both.artist = @"Art Tester";
    both.title = @"Red Art Test";
    Attach(track, both);

    XCTAssertTrue(track.hasArtistAndTitle);
}

- (void)testHasArtistAndTitleIgnoresTheFilenameFallback {
    AudioTrack *track = TrackNamed(@"a good filename.mp3");
    FakeTrackMetadata *artistOnly = [FakeTrackMetadata new];
    artistOnly.artist = @"Art Tester";
    artistOnly.title = @"a good filename";
    artistOnly.hasTitleTag = NO;
    Attach(track, artistOnly);

    XCTAssertEqualObjects(track.title, @"a good filename", @"title still falls back");
    XCTAssertFalse(track.hasArtistAndTitle, @"but that fallback is not a tagged title");
    artistOnly.hasTitleTag = YES;
    XCTAssertTrue(track.hasArtistAndTitle, @"the same text can be an explicit title");
}

- (void)testHasArtistAndTitleIsFalseWithNoMetadata {
    XCTAssertFalse(TrackNamed(@"song.mp3").hasArtistAndTitle);
}

#pragma mark - singleLineTitle

- (void)testSingleLineTitleJoinsArtistAndTitle {
    AudioTrack *track = TrackNamed(@"whatever.mp3");
    FakeTrackMetadata *both = [FakeTrackMetadata new];
    both.artist = @"Art Tester";
    both.title = @"Red Art Test";
    Attach(track, both);

    XCTAssertEqualObjects(track.singleLineTitle, @"Art Tester - Red Art Test");
}

- (void)testSingleLineTitlePrettifiesUnderscoresInTheFallback {
    XCTAssertEqualObjects(TrackNamed(@"my_great_song.mp3").singleLineTitle, @"my great song");
}

- (void)testSingleLineTitleLeavesTaggedTitlesAlone {
    // Underscore replacement is a filename affordance; a real tag is verbatim.
    AudioTrack *track = TrackNamed(@"whatever.mp3");
    FakeTrackMetadata *both = [FakeTrackMetadata new];
    both.artist = @"A";
    both.title = @"under_score";
    Attach(track, both);

    XCTAssertEqualObjects(track.singleLineTitle, @"A - under_score");
}

#pragma mark - Duration

- (void)testDurationIsUnsetUntilPublished {
    // Unpublished (-1) with no metadata falls through to nil-messaging's 0.
    AudioTrack *track = TrackNamed(@"song.mp3");
    XCTAssertEqualObjects(track.durationString, @"", @"no duration renders as empty, not 0:00");
}

- (void)testPublishedDurationRendersAndMemoizes {
    AudioTrack *track = TrackNamed(@"song.mp3");
    [track setDuration:125];
    XCTAssertEqual(track.duration, 125);
    XCTAssertEqualObjects(track.durationString, @"2:05");
    XCTAssertEqualObjects(track.durationString, @"2:05", @"second read hits the memo");
}

- (void)testDurationStringFollowsANewDuration {
    // The memo is keyed on the value, so a re-published length re-renders.
    AudioTrack *track = TrackNamed(@"song.mp3");
    [track setDuration:60];
    XCTAssertEqualObjects(track.durationString, @"1:00");
    [track setDuration:120];
    XCTAssertEqualObjects(track.durationString, @"2:00");
}

- (void)testPlayerDurationBeatsMetadataDuration {
    // The decoded length is authoritative over the tagged one.
    AudioTrack *track = TrackNamed(@"song.mp3");
    FakeTrackMetadata *tagged = [FakeTrackMetadata new];
    tagged.duration = 999;
    Attach(track, tagged);
    XCTAssertEqual(track.duration, 999, @"metadata answers until the decode publishes");

    [track setDuration:125];
    XCTAssertEqual(track.duration, 125);
}

#pragma mark - Cue rows

static AudioTrack *VibeCueRow(NSUInteger start, NSUInteger end, NSString *title, NSString *performer) {
    return [[AudioTrack alloc] initWithURL:[NSURL fileURLWithPath:@"/private/tmp/vibe-tests/mix.flac"]
                                  cueStart:start cueEnd:end title:title performer:performer
                                     sheet:[NSURL fileURLWithPath:@"/private/tmp/vibe-tests/mix.cue"]
                               trackNumber:3];
}

- (void)testACueRowNamesItselfBeforeItsFilesTags {
    AudioTrack *row = VibeCueRow(4500, 9000, @"Track Three", @"Artist Three");
    FakeTrackMetadata *tags = [FakeTrackMetadata new];
    tags.title = @"The Whole Mix";
    tags.artist = @"The DJ";
    Attach(row, tags);
    XCTAssertEqualObjects(row.displayTitle, @"Track Three");
    XCTAssertEqualObjects(row.displayArtist, @"Artist Three");
}

- (void)testACueRowWithNoPerformerTakesItsFilesArtist {
    AudioTrack *row = VibeCueRow(4500, 9000, @"Track Three", nil);
    FakeTrackMetadata *tags = [FakeTrackMetadata new];
    tags.artist = @"The DJ";
    Attach(row, tags);
    XCTAssertEqualObjects(row.displayTitle, @"Track Three");
    XCTAssertEqualObjects(row.displayArtist, @"The DJ");
}

// Every row of an image would otherwise take the image's one title.
- (void)testAnUntitledCueRowIsNamedByItsNumber {
    AudioTrack *row = VibeCueRow(4500, 9000, nil, nil);
    XCTAssertEqualObjects(row.displayTitle, @"Track 3");
    XCTAssertNil(row.displayArtist);
    FakeTrackMetadata *tags = [FakeTrackMetadata new];
    tags.title = @"The Whole Mix";
    tags.artist = @"The DJ";
    Attach(row, tags);
    XCTAssertEqualObjects(row.displayTitle, @"Track 3");
    XCTAssertEqualObjects(row.displayArtist, @"The DJ");
}

// A single-track sheet's row is the whole file, so its tags name it.
- (void)testAnUntitledWholeFileCueRowIsNamedLikeItsFile {
    AudioTrack *row = VibeCueRow(0, 0, nil, nil);
    XCTAssertEqualObjects(row.displayTitle, @"mix");
    XCTAssertNil(row.displayArtist);
}

// A tag on the image describes the whole mix, never one window of it.
- (void)testAWindowedRowSkipsItsFilesTaggedTempoAndKey {
    AudioTrack *row = VibeCueRow(4500, 9000, @"T", nil);
    FakeTrackMetadata *tags = [FakeTrackMetadata new];
    tags.bpm = 128.0f;
    tags.key = 5;
    Attach(row, tags);
    XCTAssertEqual(row.bpm, 0.0f);
    XCTAssertEqual(row.key, VibeMusicalKeyNone);
    row.detectedTempos = @[@122.0f];
    row.detectedKey = 9;
    XCTAssertEqual(row.bpm, 122.0f);
    XCTAssertEqual(row.key, 9);
}

- (void)testAWholeFileCueRowKeepsItsFilesTaggedTempo {
    AudioTrack *row = VibeCueRow(0, 0, @"T", nil);
    FakeTrackMetadata *tags = [FakeTrackMetadata new];
    tags.bpm = 128.0f;
    Attach(row, tags);
    XCTAssertFalse(row.isWindowed);
    XCTAssertEqual(row.bpm, 128.0f);
}

- (void)testAWindowedRowsDurationIsItsWindowUntilPublished {
    XCTAssertEqual(VibeCueRow(4500, 13500, nil, nil).duration, 120.0);
    AudioTrack *last = VibeCueRow(13500, 0, nil, nil);
    FakeTrackMetadata *file = [FakeTrackMetadata new];
    file.duration = 600;
    Attach(last, file);
    XCTAssertEqual(last.duration, 420.0);
    last.duration = 419.5;
    XCTAssertEqual(last.duration, 419.5);
}

- (void)testTheSourceKeyIdentifiesTheWindow {
    AudioTrack *plain = TrackNamed(@"mix.flac");
    XCTAssertFalse(plain.isWindowed);
    XCTAssertEqualObjects(plain.sourceKey, plain.url.path);
    XCTAssertEqualObjects(VibeCueRow(0, 0, @"T", nil).sourceKey, plain.url.path);
    XCTAssertEqualObjects(VibeCueRow(4500, 9000, nil, nil).sourceKey, VibeCueRow(4500, 9000, @"Other", nil).sourceKey);
    XCTAssertNotEqualObjects(VibeCueRow(0, 4500, nil, nil).sourceKey, VibeCueRow(4500, 9000, nil, nil).sourceKey);
    XCTAssertNotEqualObjects(VibeCueRow(4500, 0, nil, nil).sourceKey, plain.sourceKey);
    // Persisted waveform entries are spelled this way.
    XCTAssertEqualObjects(VibeCueRow(4500, 9000, nil, nil).sourceKey,
                          [plain.url.path stringByAppendingString:@"#4500-9000"]);
}

- (void)testOnlyTheNextWindowOfTheFileFollowsContiguously {
    AudioTrack *first = VibeCueRow(0, 4500, nil, nil);
    XCTAssertTrue(VibePlayableItemIsFollowedContiguouslyBy(first, VibeCueRow(4500, 9000, nil, nil)));
    XCTAssertFalse(VibePlayableItemIsFollowedContiguouslyBy(first, VibeCueRow(4501, 9000, nil, nil)));
    XCTAssertFalse(VibePlayableItemIsFollowedContiguouslyBy(first, nil));
    XCTAssertFalse(VibePlayableItemIsFollowedContiguouslyBy(VibeCueRow(4500, 0, nil, nil), TrackNamed(@"mix.flac")),
                   @"a window to the file's end is followed by nothing");
    AudioTrack *elsewhere = [[AudioTrack alloc] initWithURL:[NSURL fileURLWithPath:@"/private/tmp/vibe-tests/b.flac"]
                                                   cueStart:4500 cueEnd:9000 title:nil performer:nil
                                                      sheet:nil trackNumber:4];
    XCTAssertFalse(VibePlayableItemIsFollowedContiguouslyBy(first, elsewhere), @"another file is another recording");
}

#pragma mark - The convert swap's replacement

- (void)testReplacementAtURLCarriesDurationBPMAndKeyIntoTheRow {
    AudioTrack *outgoing = TrackNamed(@"a.wav");
    outgoing.duration = 123.5;
    outgoing.detectedTempos = @[@128.0f];
    outgoing.chosenBPM = 64.0f;
    outgoing.detectedKey = 18; // F#m

    AudioTrack *incoming = [outgoing replacementAtURL:TrackNamed(@"a.flac").url];
    XCTAssertNotEqual(incoming, outgoing);
    XCTAssertEqualObjects(incoming.url, TrackNamed(@"a.flac").url);
    XCTAssertEqual(incoming.duration, 123.5);
    XCTAssertEqual(incoming.detectedBPM, 128.0f);
    XCTAssertEqual(incoming.chosenBPM, 64.0f);
    XCTAssertEqual(incoming.detectedKey, 18);
}

- (void)testReplacementAtURLCarriesACueRowsWindowAndNames {
    AudioTrack *incoming = [VibeCueRow(4500, 9000, @"Row", nil) replacementAtURL:TrackNamed(@"mix.wav").url];
    XCTAssertEqual(incoming.cueStart, 4500u);
    XCTAssertEqual(incoming.cueEnd, 9000u);
    XCTAssertEqualObjects(incoming.cueTitle, @"Row");
    XCTAssertEqualObjects(incoming.cueSheetURL, TrackNamed(@"mix.cue").url);
    XCTAssertEqual(incoming.cueTrackNumber, 3);
    XCTAssertEqualObjects(incoming.url, TrackNamed(@"mix.wav").url);
}

#pragma mark - Entries

// The writer names what the row's entry carries: the tags' names and length.
- (void)testAnEntryCarriesTheRowsTaggedNamesAndLength {
    AudioTrack *track = [AudioTrack withURL:[NSURL fileURLWithPath:@"/Music/A/x.mp3"]];
    FakeTrackMetadata *tags = [FakeTrackMetadata new];
    tags.artist = @"Björk";
    tags.title = @"Jóga";
    tags.duration = 305.4;
    tags.parsedOK = YES;
    Attach(track, tags);
    NSString *text = [VibePlaylistFile m3uTextForEntries:[AudioTrack entriesForRows:@[track]] relativeToDirectory:nil];
    XCTAssertEqualObjects(text, @"#EXTM3U\n#EXTINF:305,Björk - Jóga\n/Music/A/x.mp3\n");
}

- (void)testAnUntaggedRowsEntryCarriesTheFilenameTitleAndNoLength {
    AudioTrack *track = [AudioTrack withURL:[NSURL fileURLWithPath:@"/Music/A/01_My_Track.mp3"]];
    NSString *text = [VibePlaylistFile m3uTextForEntries:[AudioTrack entriesForRows:@[track]] relativeToDirectory:nil];
    XCTAssertEqualObjects(text, @"#EXTM3U\n#EXTINF:-1,01 My Track\n/Music/A/01_My_Track.mp3\n");
}

// A cue row's entry carries its window, the sheet's names, and the window's
// length.
- (void)testACueRowsEntryCarriesItsWindowAndItsNames {
    AudioTrack *row = [[AudioTrack alloc] initWithURL:[NSURL fileURLWithPath:@"/Music/mix.flac"] cueStart:4500
                                               cueEnd:9000 title:@"Two" performer:@"DJ"
                                                sheet:[NSURL fileURLWithPath:@"/Music/mix.cue"] trackNumber:2];
    NSString *text = [VibePlaylistFile m3uTextForEntries:[AudioTrack entriesForRows:@[row]] relativeToDirectory:nil];
    XCTAssertEqualObjects(text, @"#EXTM3U\n"
                                 "#EXTINF:60,DJ - Two\n"
                                 "#EXTVLCOPT:start-time=60.000\n"
                                 "#EXTVLCOPT:stop-time=120.000\n"
                                 "#VIBE-CUE:2,4500,9000,Two,DJ,file:///Music/mix.cue\n"
                                 "/Music/mix.flac\n");
}

- (void)testRowsMadeFromEntriesKeepEachWindowAndName {
    NSData *data = [@"#VIBE-CUE:1,0,4500,A,,file:///M/mix.cue\n/M/mix.flac\n/M/b.flac\n"
            dataUsingEncoding:NSUTF8StringEncoding];
    NSArray<AudioTrack *> *rows = [AudioTrack rowsForEntries:[VibePlaylistFile entriesInM3UData:data]];
    XCTAssertEqual(rows.count, 2u);
    XCTAssertEqual(rows[0].cueEnd, 4500u);
    XCTAssertEqualObjects(rows[0].cueTitle, @"A");
    XCTAssertEqualObjects(rows[0].cueSheetURL.path, @"/M/mix.cue");
    XCTAssertEqual(rows[0].cueTrackNumber, 1);
    XCTAssertFalse(rows[1].isWindowed);
    XCTAssertNil(rows[1].cueTitle);
    XCTAssertEqualObjects(rows[1].url.path, @"/M/b.flac");
}

#pragma mark - Disk key memoization

// A directory of this test's own, removed when it ends.
- (NSURL *)tempDirectory {
    if (!_tempDirectory) {
        _tempDirectory = [NSURL fileURLWithPath:[NSTemporaryDirectory()
                stringByAppendingPathComponent:[NSString stringWithFormat:@"vibe-hash-%@",
                                                NSUUID.UUID.UUIDString]]];
        [NSFileManager.defaultManager createDirectoryAtURL:_tempDirectory
                               withIntermediateDirectories:YES
                                                attributes:nil
                                                     error:NULL];
        NSURL *directory = _tempDirectory;
        [self addTeardownBlock:^{
            [NSFileManager.defaultManager removeItemAtURL:directory error:NULL];
        }];
    }
    return _tempDirectory;
}

- (NSURL *)writeTempFileNamed:(NSString *)name contents:(NSString *)contents {
    NSURL *url = [[self tempDirectory] URLByAppendingPathComponent:name];
    [[contents dataUsingEncoding:NSUTF8StringEncoding] writeToURL:url atomically:YES];
    return url;
}

- (void)testTrackMemoizesItsKey {
    NSURL *file = [self writeTempFileNamed:@"a.mp3" contents:@"hello"];
    AudioTrack *track = [AudioTrack withURL:file];

    NSString *first = track.cacheKey;
    XCTAssertNotNil(first);

    // Deleting the file would change the answer if it were re-derived.
    [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
    XCTAssertEqualObjects(track.cacheKey, first, @"second read must hit the memo");
}

- (void)testTrackDoesNotMemoizeAFailedStat {
    // A stat failure is transient: memoizing nil would strand the track
    // uncached, e.g. a cloud file that lands a moment later.
    NSURL *file = [[self tempDirectory] URLByAppendingPathComponent:@"late.mp3"];
    AudioTrack *track = [AudioTrack withURL:file];
    XCTAssertNil(track.cacheKey);

    [self writeTempFileNamed:@"late.mp3" contents:@"arrived"];
    XCTAssertNotNil(track.cacheKey, @"a later call must retry rather than stay nil");
}

// A download that installed another version than its placeholder's: the memo
// holds the old version's key until it is retired, then answers the file's.
- (void)testAReplacedFileAnswersItsNewKeyOnceTheMemosAreRetired {
    NSURL *file = [self writeTempFileNamed:@"a.mp3" contents:@"version one"];
    AudioTrack *track = [AudioTrack withURL:file];
    AudioTrack *row = [AudioTrack withURL:file];
    NSString *old = track.cacheKey;
    XCTAssertEqualObjects(row.cacheKey, old);

    [self writeTempFileNamed:@"a.mp3" contents:@"version two, re-uploaded"];
    NSString *installed = file.cacheKey;
    XCTAssertNotEqualObjects(installed, old);
    XCTAssertEqualObjects(track.cacheKey, old, @"memoized until retired");

    [NSURL invalidateMemoizedCacheKeys];
    XCTAssertEqualObjects(track.cacheKey, installed);
    XCTAssertEqualObjects(row.cacheKey, installed, @"every track, not one");
    [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
    XCTAssertEqualObjects(track.cacheKey, installed, @"and memoized again");
}

#pragma mark - Metadata installation

- (void)testConcurrentMetadataInstallationPublishesOnlyTheWinner {
    AudioTrack *track = TrackNamed(@"song.flac");
    FakeTrackMetadata *cached = [FakeTrackMetadata new];
    cached.parsedOK = YES;
    FakeTrackMetadata *adopted = [FakeTrackMetadata new];
    adopted.parsedOK = YES;

    dispatch_semaphore_t cacheRead = dispatch_semaphore_create(0);
    dispatch_semaphore_t allowCacheInstall = dispatch_semaphore_create(0);
    XCTestExpectation *cacheAttemptFinished =
            [self expectationWithDescription:@"cache install attempted"];
    __block BOOL cacheInstalled = YES;
    __block NSUInteger publications = 0;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        dispatch_semaphore_signal(cacheRead);
        dispatch_semaphore_wait(allowCacheInstall, DISPATCH_TIME_FOREVER);
        cacheInstalled = [track installMetadataIfUnresolved:
                (AudioTrackMetadata *)cached];
        if (cacheInstalled) {
            @synchronized (track) {
                publications++;
            }
        }
        [cacheAttemptFinished fulfill];
    });

    XCTAssertEqual(dispatch_semaphore_wait(
            cacheRead, dispatch_time(DISPATCH_TIME_NOW, VIBE_TEST_HANG_TIMEOUT * NSEC_PER_SEC)), 0);
    XCTAssertTrue([track installMetadataIfUnresolved:(AudioTrackMetadata *)adopted]);
    @synchronized (track) {
        publications++;
    }
    dispatch_semaphore_signal(allowCacheInstall);
    [self waitForExpectations:@[cacheAttemptFinished] timeout:VIBE_TEST_HANG_TIMEOUT];

    XCTAssertFalse(cacheInstalled);
    XCTAssertEqual(track.metadata, (AudioTrackMetadata *)adopted);
    XCTAssertEqual(publications, 1u);
}

- (void)testQueuedDeliveryDropsAfterMetadataReplacementBeforeMainRuns {
    XCTAssertTrue(NSThread.isMainThread);
    AudioTrack *track = TrackNamed(@"song.flac");
    FakeTrackMetadata *fallback = [FakeTrackMetadata new];
    FakeTrackMetadata *cached = [FakeTrackMetadata new];
    cached.parsedOK = YES;
    Attach(track, fallback);

    dispatch_semaphore_t fallbackEnqueued = dispatch_semaphore_create(0);
    XCTestExpectation *fallbackAttempted =
            [self expectationWithDescription:@"queued fallback checked on main"];
    XCTestExpectation *cacheDelivered =
            [self expectationWithDescription:@"cache winner delivered on main"];
    __block BOOL fallbackWasDelivered = YES;
    __block NSUInteger publications = 0;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            fallbackWasDelivered = [track
                    deliverIfMetadataStillInstalled:(AudioTrackMetadata *)fallback
                                          usingBlock:^{ publications++; }];
            [fallbackAttempted fulfill];
        });
        dispatch_semaphore_signal(fallbackEnqueued);
    });

    XCTAssertEqual(dispatch_semaphore_wait(
            fallbackEnqueued, dispatch_time(DISPATCH_TIME_NOW, VIBE_TEST_HANG_TIMEOUT * NSEC_PER_SEC)), 0);
    XCTAssertTrue([track installMetadataIfUnresolved:(AudioTrackMetadata *)cached]);
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL delivered = [track
                deliverIfMetadataStillInstalled:(AudioTrackMetadata *)cached
                                      usingBlock:^{ publications++; }];
        XCTAssertTrue(delivered);
        [cacheDelivered fulfill];
    });

    [self waitForExpectations:@[fallbackAttempted, cacheDelivered] timeout:VIBE_TEST_HANG_TIMEOUT];
    XCTAssertFalse(fallbackWasDelivered);
    XCTAssertEqual(track.metadata, (AudioTrackMetadata *)cached);
    XCTAssertEqual(publications, 1u);
}

- (void)testDeliveryKeepsReplacementOutUntilObserverReturns {
    AudioTrack *track = TrackNamed(@"song.flac");
    FakeTrackMetadata *fallback = [FakeTrackMetadata new];
    FakeTrackMetadata *cached = [FakeTrackMetadata new];
    cached.parsedOK = YES;
    Attach(track, fallback);

    dispatch_semaphore_t installerStarted = dispatch_semaphore_create(0);
    dispatch_semaphore_t installerFinished = dispatch_semaphore_create(0);
    __block BOOL cacheInstalled = NO;
    BOOL fallbackDelivered = [track
            deliverIfMetadataStillInstalled:(AudioTrackMetadata *)fallback
                                  usingBlock:^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            dispatch_semaphore_signal(installerStarted);
            cacheInstalled = [track
                    installMetadataIfUnresolved:(AudioTrackMetadata *)cached];
            dispatch_semaphore_signal(installerFinished);
        });
        XCTAssertEqual(dispatch_semaphore_wait(
                installerStarted, dispatch_time(DISPATCH_TIME_NOW, VIBE_TEST_HANG_TIMEOUT * NSEC_PER_SEC)), 0);
        XCTAssertNotEqual(dispatch_semaphore_wait(installerFinished,
                dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC)), 0);
        XCTAssertEqual(track.metadata, (AudioTrackMetadata *)fallback);
    }];

    XCTAssertTrue(fallbackDelivered);
    XCTAssertEqual(dispatch_semaphore_wait(
            installerFinished, dispatch_time(DISPATCH_TIME_NOW, VIBE_TEST_HANG_TIMEOUT * NSEC_PER_SEC)), 0);
    XCTAssertTrue(cacheInstalled);
    XCTAssertEqual(track.metadata, (AudioTrackMetadata *)cached);
}


// The values the shells push from the row: its title and artist as they
// change, and its art, else its thumbnail, else the shell's placeholder. The
// artwork's dirty check and size cap are vibe-libs' tests.
- (void)testNowPlayingPublishesTheRowsValuesAndItsArtworkInOrder {
    AudioTrack *track = TrackNamed(@"cover.wav");
    FakeTrackMetadata *metadata = [FakeTrackMetadata new];
    metadata.title = @"Title";
    metadata.artist = @"Artist";
    Attach(track, metadata);
    NSMutableArray *publications = NSMutableArray.array;
    NowPlayingController *publisher = [[NowPlayingController alloc] initWithClock:^{ return 1000.0; }
            publish:^(NSDictionary *info, NowPlayingPlaybackState state) { [publications addObject:info ?: @{}]; }
            commandAvailability:^(BOOL next, BOOL previous) {}];
    NSImage *placeholder = [NSImage imageWithSize:NSMakeSize(64, 64) flipped:NO drawingHandler:^BOOL(NSRect rect) { return YES; }];
    __block NSImage *published = nil;
    void (^publish)(void) = ^{
        // As the shells fill the record from the row.
        published = track.cachedArt ?: track.cachedThumbnail ?: placeholder;
        VibeNowPlayingRecord *record = [VibeNowPlayingRecord new];
        record.sourceKey = track.sourceKey;
        record.title = track.displayTitle;
        record.artist = track.displayArtist;
        record.artwork = published;
        record.duration = 30;
        record.state = NowPlayingPlaybackStatePlaying;
        record.rate = 1;
        [publisher updateWithRecord:record];
    };
    publish();
    XCTAssertEqual(published, placeholder);
    metadata.title = @"New title";
    publish();
    metadata.artist = nil;
    publish();
    XCTAssertEqual(publications.count, 3u);
    XCTAssertEqualObjects([publications.lastObject objectForKey:MPMediaItemPropertyTitle], @"New title");
    XCTAssertNil([publications.lastObject objectForKey:MPMediaItemPropertyArtist]);

    metadata.cachedThumbnail = [NSImage imageWithSize:NSMakeSize(20, 20) flipped:NO drawingHandler:^BOOL(NSRect rect) { return YES; }];
    publish();
    XCTAssertEqual(published, metadata.cachedThumbnail);
    metadata.cachedArt = [NSImage imageWithSize:NSMakeSize(1024, 768) flipped:NO drawingHandler:^BOOL(NSRect rect) { return YES; }];
    publish();
    XCTAssertEqual(published, metadata.cachedArt, @"the art outranks the thumbnail");
    XCTAssertEqual(publications.count, 5u);
}

#pragma mark - Artwork scheduling (actual controller, controlled pixel work)

- (ArtworkDisplayController *)artController {
    NSMutableArray *renders = _artRenders = [NSMutableArray array];
    NSMutableArray *publications = _artPublications = [NSMutableArray array];
    return [[ArtworkDisplayController alloc] initWithRenderer:^(NSImage *source, NSColor *cachedColor,
            void (^completion)(NSImage *, NSColor *, BOOL)) {
        [renders addObject:@{@"source": source, @"color": cachedColor ?: NSNull.null, @"complete": [completion copy]}];
    } publication:^(NSImage *image, NSColor *color, BOOL defaultArt, BOOL dark) {
        [publications addObject:@{@"image": image ?: NSNull.null, @"color": color ?: NSNull.null,
                                 @"default": @(defaultArt), @"dark": @(dark)}];
    }];
}

- (AudioTrack *)artTrack:(NSUInteger)marker {
    AudioTrack *track = TrackNamed([NSString stringWithFormat:@"art-%lu.mp3", (unsigned long)marker]);
    FakeTrackMetadata *metadata = [FakeTrackMetadata new];
    metadata.cachedArt = [[NSImage alloc] initWithSize:NSMakeSize(marker, marker)];
    Attach(track, metadata);
    return track;
}

- (void)completeArtRender:(NSUInteger)index color:(NSColor *)color dark:(BOOL)dark {
    NSDictionary *request = _artRenders[index];
    void (^complete)(NSImage *, NSColor *, BOOL) = request[@"complete"];
    complete(request[@"source"], color, dark);
}

- (void)testArtworkRendersOnlyRunningAndNewestQueuedTrack {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *a = [self artTrack:10], *b = [self artTrack:20], *c = [self artTrack:30];
    __block NSUInteger colors = 0, backdrops = 0;
    controller.dominantColorDidChangeHandler = ^{ colors++; };
    controller.transportBackdropDidChangeHandler = ^(BOOL dark, BOOL hasArtwork) {
        backdrops++; XCTAssertFalse(dark); XCTAssertTrue(hasArtwork);
    };
    [controller updateForTrack:a];
    [controller updateForTrack:b];
    [controller updateForTrack:c];
    [controller updateForTrack:c];
    XCTAssertEqual(_artRenders.count, 1u);
    [self completeArtRender:0 color:NSColor.redColor dark:YES];
    XCTAssertEqual(_artPublications.count, 0u);
    XCTAssertEqual(colors, 0u);
    XCTAssertNil(controller.dominantArtColor);
    XCTAssertEqual(_artRenders.count, 2u);
    XCTAssertEqual(((NSImage *)_artRenders[1][@"source"]).size.width, 30);
    [self completeArtRender:1 color:NSColor.blueColor dark:NO];
    XCTAssertEqual(_artPublications.count, 1u);
    XCTAssertEqualObjects(controller.dominantArtColor, NSColor.blueColor);
    XCTAssertEqualObjects(_artPublications[0][@"color"], NSColor.blueColor);
    XCTAssertEqualObjects(_artPublications[0][@"default"], @NO);
    XCTAssertEqual(colors, 1u);
    XCTAssertEqual(backdrops, 1u);
    [controller updateForTrack:c];
    XCTAssertEqual(_artRenders.count, 2u);
}

- (void)testTransportBackdropFollowsInstalledArtworkThroughPendingAndStaleRenders {
    ArtworkDisplayController *controller = self.artController;
    NSMutableArray *backdrops = NSMutableArray.array;
    controller.transportBackdropDidChangeHandler = ^(BOOL dark, BOOL hasArtwork) {
        [backdrops addObject:@[@(dark), @(hasArtwork)]];
    };
    [controller updateForTrack:nil];
    AudioTrack *a = [self artTrack:10], *b = [self artTrack:20];
    [controller updateForTrack:a];
    XCTAssertEqualObjects(backdrops, (@[@[@YES, @NO]]));
    [self completeArtRender:0 color:NSColor.redColor dark:YES];
    [controller updateForTrack:b];
    XCTAssertEqualObjects(backdrops, (@[@[@YES, @NO], @[@YES, @YES]]));
    [controller updateForTrack:nil];
    [self completeArtRender:1 color:NSColor.blueColor dark:NO];
    XCTAssertEqualObjects(backdrops, (@[@[@YES, @NO], @[@YES, @YES], @[@YES, @NO]]));
}

- (void)testReturningToSameArtworkStillRejectsTheEarlierSubmission {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *a = [self artTrack:10], *b = [self artTrack:20];
    [controller updateForTrack:a];
    [controller updateForTrack:b];
    [controller updateForTrack:a];
    [self completeArtRender:0 color:NSColor.redColor dark:YES];
    XCTAssertEqual(_artPublications.count, 0u);
    XCTAssertEqual(_artRenders.count, 2u);
    [self completeArtRender:1 color:NSColor.redColor dark:YES];
    XCTAssertEqual(_artPublications.count, 1u);
    // The stale color is still useful for that same source on a later visit.
    [controller updateForTrack:nil];
    [controller updateForTrack:a];
    XCTAssertEqualObjects(_artRenders[2][@"color"], NSColor.redColor);
}

- (void)testMetadataReplacementOnSameTrackRejectsOldCrop {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *track = [self artTrack:10];
    [controller updateForTrack:track];
    FakeTrackMetadata *replacement = [FakeTrackMetadata new];
    replacement.cachedArt = [[NSImage alloc] initWithSize:NSMakeSize(20, 20)];
    Attach(track, replacement);
    [controller updateForTrack:track];
    [self completeArtRender:0 color:NSColor.redColor dark:YES];
    XCTAssertEqual(_artPublications.count, 0u);
    [self completeArtRender:1 color:NSColor.blueColor dark:NO];
    XCTAssertEqualObjects(controller.dominantArtColor, NSColor.blueColor);
}

- (void)testReplacingImageWithinSameMetadataRejectsOldCrop {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *track = [self artTrack:10];
    [controller updateForTrack:track];
    ((FakeTrackMetadata *)track.metadata).cachedArt = [[NSImage alloc] initWithSize:NSMakeSize(20, 20)];
    [controller updateForTrack:track];
    [self completeArtRender:0 color:NSColor.redColor dark:YES];
    XCTAssertEqual(_artPublications.count, 0u);
    [self completeArtRender:1 color:NSColor.blueColor dark:NO];
    XCTAssertEqual(_artPublications.count, 1u);
}

- (void)testClosingCancelsQueuedArtworkAndRejectsRunningResult {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *a = [self artTrack:10], *b = [self artTrack:20];
    [controller updateForTrack:a];
    [controller updateForTrack:b];
    [controller updateForTrack:nil];
    [self completeArtRender:0 color:NSColor.redColor dark:YES];
    XCTAssertEqual(_artRenders.count, 1u);
    XCTAssertEqual(_artPublications.count, 1u);
    XCTAssertEqualObjects(_artPublications[0][@"default"], @YES);
    XCTAssertNil(controller.dominantArtColor);
}

- (void)testSlowPlaceholderKeepsCurrentCropEligibleToInstall {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *a = [self artTrack:10], *b = [self artTrack:20];
    __block AudioTrack *current = a;
    controller.currentTrackProvider = ^{ return current; };
    [controller updateForTrack:a];
    [self completeArtRender:0 color:NSColor.redColor dark:YES];
    current = b;
    [controller updateForTrack:b];
    XCTAssertEqualObjects(controller.dominantArtColor, NSColor.redColor);
    [controller showPlaceholderForSlowLoad];
    XCTAssertNil(controller.dominantArtColor);
    XCTAssertEqualObjects(_artPublications.lastObject[@"default"], @YES);
    [self completeArtRender:1 color:NSColor.blueColor dark:NO];
    XCTAssertEqualObjects(controller.dominantArtColor, NSColor.blueColor);
    [controller showPlaceholderForSlowLoad];
    XCTAssertEqual(_artPublications.count, 3u, @"Installed current art survives the slow-open timer");
}

- (void)testSharedCoverTransfersOwnershipWithoutAnotherRender {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *a = [self artTrack:10], *b = [self artTrack:20];
    ((FakeTrackMetadata *)b.metadata).cachedArt = a.metadata.cachedArt;
    controller.currentTrackProvider = ^{ return b; };
    [controller updateForTrack:a];
    [self completeArtRender:0 color:NSColor.redColor dark:YES];
    [controller updateForTrack:b];
    [controller showPlaceholderForSlowLoad];
    XCTAssertEqual(_artRenders.count, 1u);
    XCTAssertEqual(_artPublications.count, 1u);
    XCTAssertEqualObjects(controller.dominantArtColor, NSColor.redColor);
}

- (void)testDeferredArtworkLoadChecksCurrentTrackAndMetadata {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *a = [self artTrack:10], *b = [self artTrack:20];
    [controller updateForTrack:b];
    [self completeArtRender:0 color:NSColor.blueColor dark:YES];
    FakeTrackMetadata *metadata = (FakeTrackMetadata *)a.metadata;
    metadata.cachedArt = nil;
    metadata.artNeedsLoad = YES;
    __block AudioTrack *current = a;
    controller.currentTrackProvider = ^{ return current; };
    [controller updateForTrack:a];
    XCTAssertEqualObjects(controller.dominantArtColor, NSColor.blueColor, @"Unresolved art keeps the installed image");
    XCTAssertTrue(metadata.artStillWanted());
    current = b;
    XCTAssertFalse(metadata.artStillWanted());
    current = a;
    Attach(a, [FakeTrackMetadata new]);
    XCTAssertFalse(metadata.artStillWanted());
    // The metadata owner normally releases its callbacks after delivery.
    metadata.artStillWanted = nil;
    metadata.artCompletion = nil;
}

- (void)testPlaybackChangeDemotesOnlyTheDepartingTracksDecodedArt {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *a = [self artTrack:10], *b = [self artTrack:20];
    FakeTrackMetadata *old = (FakeTrackMetadata *)a.metadata;
    [controller trackDidStartPlaying:a];
    [controller trackDidStartPlaying:a];
    XCTAssertEqual(old.discardedArtCount, 0u);
    [controller trackDidStartPlaying:b];
    XCTAssertEqual(old.discardedArtCount, 1u);
    XCTAssertNil(old.cachedArt);
    XCTAssertNotNil(b.metadata.cachedArt);
}

- (void)testDeferredArtworkDistinguishesStillLoadingFromKnownArtlessness {
    ArtworkDisplayController *controller = self.artController;
    AudioTrack *old = [self artTrack:10], *pending = [self artTrack:20];
    [controller updateForTrack:old];
    [self completeArtRender:0 color:NSColor.redColor dark:YES];
    FakeTrackMetadata *metadata = (FakeTrackMetadata *)pending.metadata;
    metadata.cachedArt = nil;
    metadata.artNeedsLoad = YES;
    controller.currentTrackProvider = ^{ return pending; };
    __block NSUInteger resolved = 0;
    __weak ArtworkDisplayController *weakController = controller;
    controller.artDidResolveHandler = ^{ resolved++; [weakController updateForTrack:pending]; };
    [controller updateForTrack:pending];
    metadata.artCompletion(nil);
    XCTAssertEqual(_artPublications.count, 1u);
    XCTAssertEqualObjects(controller.dominantArtColor, NSColor.redColor);
    [controller updateForTrack:pending]; // Retry after the unresolved completion.
    metadata.cachedArt = [[NSImage alloc] initWithSize:NSMakeSize(20, 20)];
    metadata.artNeedsLoad = NO;
    metadata.artCompletion(metadata.cachedArt);
    XCTAssertEqual(resolved, 1u);
    [self completeArtRender:1 color:NSColor.blueColor dark:NO];
    XCTAssertEqualObjects(controller.dominantArtColor, NSColor.blueColor);
    metadata.cachedArt = nil;
    metadata.artNeedsLoad = YES;
    [controller updateForTrack:pending];
    metadata.artNeedsLoad = NO;
    metadata.artCompletion(nil);
    XCTAssertEqual(_artPublications.count, 3u);
    XCTAssertEqualObjects(_artPublications.lastObject[@"default"], @YES);
    XCTAssertNil(controller.dominantArtColor);
    metadata.artStillWanted = nil;
    metadata.artCompletion = nil;
}

@end
