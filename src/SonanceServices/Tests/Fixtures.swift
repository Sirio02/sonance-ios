import Foundation

/// Synthetic catalog answers shaped like the real MusicBrainz and iTunes Search JSON. Every artist, title, album,
/// venue and ID is invented; URLs point to `example.invalid`.
enum Fixtures {
    /// A MusicBrainz recording search page covering the prior rules:
    /// 1. album beats compilation (prior 1.0, album/year/release group from the album release), feat credit, aliases;
    /// 2. live-only release + "live" disambiguation (0.7, × 0.8 for a studio file);
    /// 3. official compilation with a "Various Artists" release credit (0.85);
    /// 4. bootleg single (1.0 × 0.9), null length;
    /// 5. no releases (0.8);
    /// 6. empty title (skipped).
    static let musicBrainzSearch: String = """
    {"created":"2026-01-01T00:00:00.000Z","count":6,"offset":0,"recordings":[
      {"id":"a1b2c3d4-0001-4000-8000-000000000001","score":100,"title":"Glass Meridian","length":201000,
       "disambiguation":"","video":null,
       "artist-credit":[
         {"name":"Orla Venn","joinphrase":" feat. ","artist":{"id":"c0000000-0000-4000-8000-000000000001",
          "name":"Orla Venn","sort-name":"Venn, Orla","aliases":[{"name":"Orla V.","sort-name":"V., Orla"},
          {"name":"Orla Venn","sort-name":"Venn, Orla"}]}},
         {"name":"Tomas Reed","joinphrase":"","artist":{"id":"c0000000-0000-4000-8000-000000000002",
          "name":"Tomas Reed","sort-name":"Reed, Tomas"}}],
       "first-release-date":"2004-03-15",
       "releases":[
         {"id":"d0000000-0000-4000-8000-000000000002","title":"Harbor Songs Vol. 2","status":"Official",
          "date":"2009","country":"XE",
          "artist-credit":[{"name":"Various Artists","artist":{"id":"c0000000-0000-4000-8000-000000000099",
           "name":"Various Artists"}}],
          "release-group":{"id":"b0000000-0000-4000-8000-000000000002","primary-type":"Album",
           "secondary-types":["Compilation"]}},
         {"id":"d0000000-0000-4000-8000-000000000001","title":"Northern Lanterns","status":"Official",
          "date":"2004-03-15","country":"XE",
          "release-group":{"id":"b0000000-0000-4000-8000-000000000001","primary-type":"Album"}}]},
      {"id":"a1b2c3d4-0002-4000-8000-000000000002","score":91,"title":"Copper Tide","length":245500,
       "disambiguation":"live, 2011-06-02: Example Hall",
       "artist-credit":[{"name":"The Hollow Lanterns","artist":{"name":"The Hollow Lanterns"}}],
       "releases":[
         {"title":"Live at the Example Hall","status":"Official","date":"2012-01-20",
          "release-group":{"id":"b0000000-0000-4000-8000-000000000003","primary-type":"Album",
           "secondary-types":["Live"]}}]},
      {"id":"a1b2c3d4-0003-4000-8000-000000000003","score":88,"title":"Saltwater Hymn","length":180000,
       "artist-credit":[{"name":"Mira Solenne","artist":{"name":"Mira Solenne"}}],
       "releases":[
         {"title":"Summer Shelf 2015","status":"Official","date":"2015-07",
          "artist-credit":[{"name":"Various Artists","artist":{"name":"Various Artists"}}],
          "release-group":{"id":"b0000000-0000-4000-8000-000000000004","primary-type":"Album",
           "secondary-types":["Compilation"]}}]},
      {"id":"a1b2c3d4-0004-4000-8000-000000000004","score":80,"title":"Paper Kites at Dawn","length":null,
       "artist-credit":[{"name":"Dune Arcade","artist":{"name":"Dune Arcade"}}],
       "releases":[
         {"title":"Paper Kites at Dawn","status":"Bootleg",
          "release-group":{"id":"b0000000-0000-4000-8000-000000000005","primary-type":"Single"}}]},
      {"id":"a1b2c3d4-0005-4000-8000-000000000005","score":75,"title":"Quiet Engine","length":199000,
       "artist-credit":[{"name":"Lumen Fold","artist":{"name":"Lumen Fold"}}]},
      {"id":"a1b2c3d4-0006-4000-8000-000000000006","score":60,"title":"","artist-credit":[]}
    ]}
    """

    static let musicBrainzEmpty: String = """
    {"created":"2026-01-01T00:00:00.000Z","count":0,"offset":0,"recordings":[]}
    """

    /// iTunes Search results with the artwork, preview and store fields the real API sends (never decoded).
    static let iTunesSearch: String = """
    {"resultCount":4,"results":[
      {"wrapperType":"track","kind":"song","artistId":1001,"collectionId":2001,"trackId":3001,
       "artistName":"Orla Venn & Tomas Reed","collectionName":"Northern Lanterns","trackName":"Glass Meridian",
       "artworkUrl30":"https://example.invalid/art/30.jpg","artworkUrl60":"https://example.invalid/art/60.jpg",
       "artworkUrl100":"https://example.invalid/art/100.jpg","previewUrl":"https://example.invalid/preview.m4a",
       "trackViewUrl":"https://example.invalid/track","trackTimeMillis":201000,"primaryGenreName":"Pop"},
      {"wrapperType":"track","kind":"song","artistName":"Orla Venn feat. Tomas Reed",
       "collectionName":"Glass Meridian (Live)","trackName":"Glass Meridian","trackTimeMillis":230500,
       "artworkUrl100":"https://example.invalid/art/live100.jpg"},
      {"wrapperType":"track","kind":"song","artistName":"Featherline","collectionName":"Small Hours",
       "trackName":"Night Ferry","trackTimeMillis":187000},
      {"wrapperType":"track","kind":"song","artistName":"Nobody Listed"}
    ]}
    """

    static let iTunesEmpty: String = """
    {"resultCount":0,"results":[]}
    """

    /// One MusicBrainz recording on an official album.
    static func musicBrainzOne(title: String, artist: String, lengthMs: Int) -> String {
        return """
        {"created":"2026-01-01T00:00:00.000Z","count":1,"offset":0,"recordings":[
          {"id":"a1b2c3d4-0100-4000-8000-000000000100","score":100,"title":"\(title)","length":\(lengthMs),
           "artist-credit":[{"name":"\(artist)","artist":{"name":"\(artist)"}}],
           "releases":[{"title":"Invented Album","status":"Official","date":"2020-02-02",
             "release-group":{"id":"b0000000-0000-4000-8000-000000000100","primary-type":"Album"}}]}
        ]}
        """
    }

    /// One iTunes song.
    static func iTunesOne(title: String, artist: String, lengthMs: Int) -> String {
        return """
        {"resultCount":1,"results":[
          {"wrapperType":"track","kind":"song","artistName":"\(artist)","collectionName":"Invented Album",
           "trackName":"\(title)","trackTimeMillis":\(lengthMs),"artworkUrl100":"https://example.invalid/art.jpg"}
        ]}
        """
    }
}
