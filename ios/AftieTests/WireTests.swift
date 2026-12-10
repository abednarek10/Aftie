import AftieCore
import AftieIngest
import Foundation
import Testing
@testable import Aftie

/// The client's half of the Sync v2 and search v2 contracts (supabase/migrations/20261209000000_sync_v2.sql,
/// supabase/functions/events/index.ts), checked against hand-written server JSON.
@Suite("Wire contracts")
struct WireTests {
    private func object(_ v: JSONValue) throws -> [String: JSONValue] { try #require(v.objectValue) }

    @Test func opsUseTheServersNames() {
        let id = UUID()
        #expect(WireMutation.op(.patchEntry(id: id, fields: EntryPatch(fields: [.rating]))) == "entry.patch")
        #expect(WireMutation.op(.deleteEntry(id: id)) == "entry.delete")
        #expect(WireMutation.op(.deleteManualEvent(eventID: id)) == "manual_event.delete")
        #expect(WireMutation.op(.updateProfile(ProfileRow(id: id, displayName: "A"))) == "profile.patch")
        #expect(WireMutation.op(.track(AnalyticsRow(userID: id, name: "show_added", properties: [:], occurredAt: .now))) == "analytics.track")
    }

    @Test func aPatchSendsOnlyItsFieldsWithExplicitNulls() throws {
        let id = UUID()
        let item = OutboxItem(id: UUID(), mutation: .patchEntry(id: id, fields: EntryPatch(fields: [.rating, .status], status: .attended,
                                                                                          rating: nil)))
        let wire = try object(WireMutation.encode(item))
        #expect(wire["id"] == .string(item.id.uuidString))
        #expect(wire["op"] == .string("entry.patch"))
        let data = try object(try #require(wire["data"]))
        #expect(data["id"] == .string(id.uuidString))
        let fields = try object(try #require(data["fields"]))
        #expect(Set(fields.keys) == ["rating", "status"], "only the changed columns")
        #expect(fields["rating"] == .null, "clearing a rating is an explicit null")
        #expect(fields["status"] == .string("attended"))
    }

    @Test func anInsertCarriesTheFullRowAndIntegerRatings() throws {
        let row = EntryRow(id: UUID(), userID: UUID(), eventID: UUID(), status: .going, rating: 7, caption: nil, setsSeen: [],
                           isPrivate: true, addedVia: "search")
        let wire = try object(WireMutation.encode(OutboxItem(id: UUID(), mutation: .upsertEntry(row))))
        #expect(wire["op"] == .string("entry.insert"))
        let data = try object(try #require(wire["data"]))
        #expect(data["event_id"] == .string(row.eventID.uuidString))
        #expect(data["rating"] == .int(7), "a smallint column needs 7, not 7.0")
        #expect(data["caption"] == .null)
        #expect(data["added_via"] == .string("search"))
        let json = String(data: try JSONEncoder().encode(JSONValue.object(data)), encoding: .utf8) ?? ""
        #expect(json.contains("\"rating\":7"))
    }

    @Test func stage1OutboxPayloadsStillDecode() throws {
        let id = UUID(), user = UUID(), event = UUID()
        let stage1 = """
        {"upsertEntry":{"_0":{"id":"\(id)","user_id":"\(user)","event_id":"\(event)","status":"attended","rating":null,\
        "caption":"loud","sets_seen":[],"is_private":true}}}
        """
        let m = try Mutation.decoder.decode(Mutation.self, from: Data(stage1.utf8))
        #expect(m == .upsertEntry(EntryRow(id: id, userID: user, eventID: event, status: .attended, rating: nil, caption: "loud",
                                           setsSeen: [], isPrivate: true)))
        #expect(m.fieldsMask == "*")
    }

    @Test func applyResultsDecode() throws {
        let a = UUID(), b = UUID(), row = UUID()
        let json = """
        {"results":[{"id":"\(a)","op":"entry.insert","status":"ok","row_id":"\(row)","row_version":42,"replayed":true},
                    {"id":"\(b)","op":"entry.patch","status":"conflict","code":"gone"},
                    {"id":"not-a-uuid","op":"x","status":"rejected","code":"invalid_mutation_id"}]}
        """
        let results = try WireDates.decoder.decode(ApplyMutationsResponse.self, from: Data(json.utf8)).results
        #expect(results.count == 3)
        #expect(results[0] == MutationResult(id: a, status: .ok, rowID: row, rowVersion: 42, replayed: true))
        #expect(results[1].isGone)
        #expect(results[2].id == nil && results[2].status == .rejected)
    }

    @Test func aPullChangesPageDecodes() throws {
        let user = UUID(), entry = UUID(), event = UUID(), venue = UUID(), artist = UUID()
        let json = """
        {"entries":[{"id":"\(entry)","user_id":"\(user)","event_id":"\(event)","status":"attended","rating":8,"caption":null,
           "sets_seen":[],"sets_planned":[],"is_private":true,"created_at":"2026-12-09T10:11:12.123456+00:00",
           "updated_at":"2026-12-09T10:11:13+00:00","recapped_at":null,"added_via":"search","row_version":1207}],
         "follows":[],"photos":[],
         "tombstones":[{"entity":"entry","row_id":"\(UUID())","row_version":1199}],
         "settings":null,"profile":null,
         "events":[{"id":"\(event)","type":"show","name":"Wet Leg","venue_id":"\(venue)","starts_on":"2026-03-14","ends_on":null,
           "external_ids":{"setlistfm":"3bd6f0a4","ticketmaster":null,"tour":7},"created_by":null,
           "starts_at":"2026-03-14T20:15:00+00:00","doors_at":"2026-03-14T19:00:00Z","status":"scheduled","series_id":null,
           "ticket_url":"https://www.ticketmaster.com/event/1","image_url":null,"source":"ticketmaster","fetched_at":null,
           "row_version":1100,"lineup":[{"artist_id":"\(artist)","billing_order":0}]}],
         "venues":[{"id":"\(venue)","name":"O2 Academy Brixton","city":"London","region":null,"country":"GB","lat":51.4651,"lng":-0.1149,
           "external_ids":{},"created_by":null,"timezone":"Europe/London","source":"ticketmaster","fetched_at":null,"row_version":5}],
         "artists":[{"id":"\(artist)","name":"Wet Leg","external_ids":{"mbid":"x"},"created_by":null,"source":"setlistfm",
           "fetched_at":null,"row_version":6}],
         "series":[],"performances":[],"next":1207,"more":false,"resync":false}
        """
        let page = try WireDates.decoder.decode(ChangeSet.self, from: Data(json.utf8))
        #expect(page.entries.first?.rowVersion == 1207)
        #expect(page.entries.first?.addedVia == "search")
        #expect(page.entries.first?.createdAt != nil, "microsecond timestamps parse")
        #expect(page.events.first?.externalIDs == ["setlistfm": "3bd6f0a4"], "non-string ids are skipped, not fatal")
        #expect(page.events.first?.lineup?.first?.artistID == artist)
        #expect(page.events.first?.doorsAt != nil)
        #expect(page.venues.first?.timezone == "Europe/London")
        #expect(page.tombstones.count == 1)
        #expect(page.next == 1207 && !page.more && !page.resync)
    }

    @Test func aResyncAnswerDecodes() throws {
        let page = try WireDates.decoder.decode(ChangeSet.self, from: Data(#"{"resync":true,"next":0,"more":false}"#.utf8))
        #expect(page.resync)
        #expect(page.entries.isEmpty)
    }

    @Test func timestampsInEveryShapeTheServerSends() {
        let base = WireDates.parse("2026-12-09T10:11:12Z")
        #expect(base != nil)
        #expect(WireDates.parse("2026-12-09T10:11:12+00:00") == base)
        #expect(WireDates.parse("2026-12-09 10:11:12+00") == base)
        let micro = WireDates.parse("2026-12-09T10:11:12.250000+00:00")
        #expect(micro.map { $0.timeIntervalSince(base!) } == 0.25)
        #expect(WireDates.parse("not a date") == nil)
    }

    @Test func searchV2ResultsDecodeWithoutASetlistID() throws {
        let json = """
        {"results":[{"event_id":"\(UUID())","setlistfm_id":null,"ticketmaster_id":"G5v","type":"show","name":"Wet Leg",
          "starts_on":"2027-03-14","ends_on":null,"starts_at":null,"doors_at":"2027-03-14T19:00:00Z","status":"scheduled",
          "source":"ticketmaster","sources":["ticketmaster"],"artist":{"id":"\(UUID())","name":"Wet Leg","mbid":null,"ticketmaster_id":"K8"},
          "lineup":[{"id":"\(UUID())","name":"Wet Leg","billing_order":0}],
          "venue":{"id":"\(UUID())","name":"Alexandra Palace","city":"London","region":null,"country":"GB","lat":null,"lng":null,
            "timezone":"Europe/London","setlistfm_id":null,"ticketmaster_id":"KovZ"},
          "ticket_url":"https://www.ticketmaster.com/x","image_url":null,"song_count":0}],
         "source":"merged","sources":["ticketmaster"],"cached":false,"partial":true,"attribution":[]}
        """
        let page = try WireDates.decoder.decode(SearchPage.self, from: Data(json.utf8))
        #expect(page.partial)
        let r = try #require(page.results.first)
        #expect(r.setlistfmID == nil)
        #expect(r.title == "Wet Leg")
        #expect(r.venue?.timezone == "Europe/London")
        #expect(r.doorsAt != nil)
    }

    @Test func resolveURLAnswersDecode() throws {
        let unresolved = #"{"status":"unresolved","reason":"unsupported_site","provider":null,"candidate":null,"refs":[],"matches":[],"partial":false}"#
        let r = try WireDates.decoder.decode(ResolveURLResult.self, from: Data(unresolved.utf8))
        #expect(r.status == "unresolved")
        #expect(r.events.isEmpty)
    }

    @Test func aKeptPhotoSendsOnlyItsCloudIdentifier() throws {
        let row = EntryPhotoRow(id: UUID(), entryID: UUID(), cloudIdentifier: "ABC123:001:Ld3z", position: 1)
        let wire = try object(WireMutation.encode(OutboxItem(id: UUID(), mutation: .upsertEntryPhoto(row))))
        #expect(wire["op"] == .string("entry_photo.upsert"))
        let data = try object(try #require(wire["data"]))
        #expect(Set(data.keys) == ["id", "entry_id", "cloud_identifier", "position"], "no local id, no time, no place")
        #expect(data["cloud_identifier"] == .string("ABC123:001:Ld3z"))
        let m = Mutation.upsertEntryPhoto(row)
        #expect(m.entryID == row.entryID)
        #expect(m.fieldsMask == "photos", "tied to the show, but it dirties no entry column")
    }

    @Test func resolveAnswersDecodeInTupleOrder() throws {
        let a = UUID(), b = UUID()
        func card(_ id: UUID, _ artist: String) -> String {
            """
            {"event_id":"\(id)","setlistfm_id":"s1","ticketmaster_id":null,"type":"show","name":"\(artist)","starts_on":"2025-11-02",
             "ends_on":null,"starts_at":null,"doors_at":null,"status":"scheduled","artist":{"id":"\(UUID())","name":"\(artist)"},
             "lineup":null,"venue":{"id":"\(UUID())","name":"Royal Albert Hall","city":"London","region":null,"country":"GB"},
             "ticket_url":null,"song_count":21}
            """
        }
        let json = """
        {"matches":[
          {"kind":"tuple","idx":1,"candidates":[]},
          {"kind":"tuple","idx":0,"candidates":[{"event":\(card(a, "Wilco")),"artist_sim":null,"venue_sim":1,"date_sim":1},
                                                 {"event":{"broken":true},"artist_sim":null,"venue_sim":1,"date_sim":1}]},
          {"kind":"tuple","idx":2,"candidates":[{"event":\(card(b, "Big Thief")),"artist_sim":0.97,"venue_sim":null,"date_sim":0.6}]},
          {"kind":"tuple","idx":3,"candidates":[],"error":"invalid"}
        ],"partial":false}
        """
        let r = try WireDates.decoder.decode(ResolveResponse.self, from: Data(json.utf8))
        let answers = r.answers(tupleCount: 4)
        #expect(answers.count == 4)
        #expect(answers[0]?.map(\.eventKey) == [a.uuidString], "a malformed candidate is skipped, not fatal")
        #expect(answers[0]?.first?.venueSim == 1)
        #expect(answers[1]?.isEmpty == true, "nothing there")
        #expect(answers[2]?.first?.dateSim == 0.6)
        #expect(answers[3] == nil, "an invalid tuple is not an answer")

        let partial = #"{"matches":[{"kind":"tuple","idx":0,"candidates":[]}],"partial":true}"#
        let p = try WireDates.decoder.decode(ResolveResponse.self, from: Data(partial.utf8))
        #expect(p.answers(tupleCount: 1)[0] == nil, "out of time is not 'nothing there'")
    }
}
