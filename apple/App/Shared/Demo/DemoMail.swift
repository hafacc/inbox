#if DEBUG
  import CoreGraphics
  import Foundation
  import ImageIO
  import InboxCore
  import UniformTypeIdentifiers

  /// a made-up file a demo message carries.
  struct DemoFile {
    /// its name.
    var filename: String
    /// its content type.
    var mimeType: String
    /// its bytes.
    var data: Data
  }

  /// one made-up message before it becomes a Gmail message.
  struct DemoMessage {
    /// message id.
    var id: String
    /// sender.
    var from: Person
    /// to recipients.
    var to: [Person]
    /// cc recipients.
    var cc: [Person]
    /// when Gmail received it.
    var date: Date
    /// subject.
    var subject: String
    /// its plain text, or nil to take its HTML's.
    var text: String?
    /// its HTML, if any.
    var html: String?
    /// whether it is unread.
    var unread: Bool
    /// whether it is a draft.
    var draft: Bool
    /// its own labels, or nil for the thread's.
    var labels: [String]?
    /// its history id.
    var historyId: String
    /// headers beyond the usual ones (`List-Unsubscribe`, …).
    var extraHeaders: [GmailHeader] = []
    /// an iCalendar part it carries, if any.
    var calendar: String?
    /// files it carries.
    var attachments: [DemoFile] = []
  }

  /// the demo's made-up inbox, dated from `now`.
  ///
  /// about two weeks of mail from invented people and companies (every address on example domains),
  /// bundles, pins, snoozes (one woken early by a reply, one with a reply a filter kept out of the
  /// inbox), todos, drafts, a scheduled send and learned snooze and send times. Messages are
  /// Gmail's own shape, read by the same rules a signed-in account's are.
  struct DemoMail {
    /// the demo account's address.
    static let accountEmail = "alex.morgan@example.com"
    /// the demo account as a sender.
    static let me = Person(name: "Alex Morgan", email: accountEmail)

    /// a made-up contact.
    static let maya = Person(name: "Maya Chen", email: "maya.chen@example.com")
    /// a made-up contact.
    static let jordan = Person(name: "Jordan Park", email: "jordan@parkstudio.example")
    /// a made-up contact.
    static let priya = Person(name: "Priya Natarajan", email: "priya@lattice.example")
    /// a made-up contact.
    static let sam = Person(name: "Sam Okafor", email: "sam.okafor@lattice.example")
    /// a made-up contact.
    static let elena = Person(name: "Elena Rossi", email: "elena.rossi@example.org")
    /// a made-up contact.
    static let marcus = Person(name: "Marcus Bell", email: "marcus@bellandco.example")
    /// a made-up contact.
    static let hannah = Person(name: "Hannah Weiss", email: "hannah.weiss@example.net")
    /// a made-up contact.
    static let olivia = Person(name: "Olivia Grant", email: "olivia.grant@example.com")
    /// a made-up contact.
    static let tomas = Person(name: "Tomás Herrera", email: "tomas@herrera-legal.example")
    /// a made-up contact.
    static let ben = Person(name: "Ben Carter", email: "ben.carter@example.org")
    /// a made-up contact.
    static let nina = Person(name: "Nina Alvarez", email: "nina@lattice.example")

    /// people the composer suggests.
    static let contacts = [
      maya, jordan, priya, sam, elena, marcus, hannah, olivia, tomas, ben, nina,
      Person(name: "Grace Liu", email: "grace.liu@example.com"),
      Person(name: "Daniel Novak", email: "dnovak@example.net"),
    ]

    /// the history id the demo's snoozes were written at.
    static let snoozeWatermark = "5"
    /// the history id of the reply that wakes the book club thread early.
    static let wokenHistoryId = "7"
    /// the history id of the reply a filter kept out of the inbox, which leaves its snooze.
    static let skippedHistoryId = "8"

    /// the threads.
    let threads: [DemoBackend.StoredThread]
    /// the labels.
    let labels: [MailLabel]
    /// the account's Firestore state.
    let account: AccountState
    /// the drafts by id.
    let drafts: [String: Draft]
    /// the Gmail filters.
    let filters: [GmailFilter] = [
      GmailFilter(
        id: "filter-receipts", criteria: GmailFilterCriteria(from: "orders@trailhead.example"),
        action: GmailFilterAction(addLabelIds: [Self.purchases], removeLabelIds: ["INBOX"])),
      GmailFilter(
        id: "filter-flights", criteria: GmailFilterCriteria(from: "trips@skylineair.example"),
        action: GmailFilterAction(addLabelIds: [Self.travel, "STARRED"])),
      GmailFilter(
        id: "filter-newsletter",
        criteria: GmailFilterCriteria(subject: "weekly digest", hasAttachment: false),
        action: GmailFilterAction(removeLabelIds: ["INBOX", "UNREAD"])),
    ]
    /// gmail's history since the snoozes, as the check for newer mail reads it.
    let history: [ScannedRecord]

    private static let updates = "CATEGORY_UPDATES"
    private static let promotions = "CATEGORY_PROMOTIONS"
    private static let social = "CATEGORY_SOCIAL"
    private static let purchases = "Label_purchases"
    private static let travel = "Label_travel"
    private static let family = "Label_family"

    init(now: Date) {
      func ago(minutes: Int = 0, hours: Int = 0, days: Int = 0) -> Date {
        now.addingTimeInterval(-TimeInterval(minutes * 60 + hours * 3600 + days * 86_400))
      }
      func at(daysAhead: Int, hour: Int, minute: Int = 0) -> Date {
        let day = Calendar.current.date(byAdding: .day, value: daysAhead, to: now) ?? now
        return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
      }
      var counter = 0
      func message(
        _ from: Person, to: [Person] = [DemoMail.me], cc: [Person] = [], _ date: Date,
        _ subject: String, text: String = "", html: String? = nil, unread: Bool = false,
        draft: Bool = false, labels: [String]? = nil, historyId: String = "3", id: String? = nil,
        headers: [GmailHeader] = [], calendar: String? = nil, attachments: [DemoFile] = []
      ) -> DemoMessage {
        counter += 1
        return DemoMessage(
          id: id ?? "m\(counter)", from: from, to: to, cc: cc, date: date, subject: subject,
          text: text.isEmpty ? nil : text, html: html, unread: unread, draft: draft,
          labels: labels, historyId: historyId, extraHeaders: headers, calendar: calendar,
          attachments: attachments)
      }
      func thread(_ id: String, _ labels: Set<String>, _ messages: [DemoMessage])
        -> DemoBackend.StoredThread
      {
        DemoBackend.StoredThread(
          id: id,
          messages: messages.map { message in
            var own = message.labels.map(Set.init) ?? labels
            if message.from.email == DemoMail.accountEmail && !message.draft {
              own.insert(SystemLabel.sent)
            }
            if message.unread { own.insert(SystemLabel.unread) }
            if message.draft { own = [SystemLabel.draft] }
            return Self.gmailMessage(message, threadId: id, labels: own)
          })
      }
      let inbox = SystemLabel.inbox
      let pinned = SystemLabel.starred
      let important = SystemLabel.important

      let dinner = "Dinner Saturday?"
      let contract = "Contract draft v2"
      let invoice = "Quick question about the invoice"
      let book = "Book club — next pick"
      let taxes = "Tax documents checklist"
      // older offers, so Promotions holds more than its first page and pages in the open bundle.
      let offers: [(String, String, String)] = [
        ("Maple Books", "books.example", "Three for two on paperbacks"),
        ("Glow Candles", "glowcandles.example", "Our autumn scents are back"),
        ("Fern & Pot", "fernandpot.example", "Houseplants that thrive in low light"),
        ("Velo Supply", "velosupply.example", "Free tune-up with any new bike"),
        ("Tidewater Tea", "tidewatertea.example", "A sampler of five green teas"),
        ("Brightside Cinema", "brightside.example", "Members' night: two films, one ticket"),
        ("Copper Kitchen", "copperkitchen.example", "Cast iron, seasoned and ready"),
        ("Wander Maps", "wandermaps.example", "Print your own trail map"),
        ("Pebble Toys", "pebbletoys.example", "Wooden puzzles for every age"),
        ("Loft Linens", "loftlinens.example", "Sheets made from washed linen"),
        ("Harvest Box", "harvestbox.example", "This week's box: squash and apples"),
        ("Summit Gear", "summitgear.example", "Last call on rain shells"),
      ]
      let offerThreads = offers.enumerated().map { index, offer in
        let (name, domain, subject) = offer
        return thread(
          "t-offer-\(index)", [inbox, Self.promotions],
          [
            message(
              Person(name: name, email: "news@\(domain)"), ago(days: 13 + index), subject,
              html: Self.letter("<p>\(subject).</p>"))
          ])
      }

      threads =
        [
          thread(
            "t-dinner", [inbox, Self.family],
            [
              message(
                Self.maya, to: [Self.me, Self.jordan], ago(hours: 5), dinner,
                text: """
                  Hi both,

                  Are you free for dinner on Saturday? There's a new Basque place on Harbor Street \
                  that's supposed to be wonderful. I can book for 19:30.

                  Maya
                  """),
              message(
                Self.me, to: [Self.maya, Self.jordan], ago(hours: 4), "Re: \(dinner)",
                text: "I'm in! 19:30 works for me. Should we ask Elena too?"),
              message(
                Self.maya, to: [Self.me, Self.jordan], ago(hours: 3), "Re: \(dinner)",
                text: "Yes, good idea. I'll text her. Booking for four just in case."),
              message(
                Self.jordan, to: [Self.maya, Self.me], ago(minutes: 40), "Re: \(dinner)",
                text: """
                  Count me in. I might be ten minutes late, I'm coming straight from the studio.

                  Jordan
                  """, unread: true),
            ]),
          thread(
            "t-q4", [inbox, important],
            [
              message(
                Self.priya, to: [Self.me], cc: [Self.sam, Self.nina], ago(minutes: 25),
                "Q4 planning doc — comments welcome",
                html: Self.letter(
                  """
                  <p>Hi Alex,</p>
                  <p>The Q4 planning doc is ready for a first pass. The big questions are in the
                  <b>Priorities</b> section; I'd love your read on the onboarding work before Friday.</p>
                  <ul><li>Roadmap for the mobile app</li><li>Hiring plan for two engineers</li>
                  <li>Budget for the offsite</li></ul>
                  <p>Thanks!<br>Priya</p>
                  """), unread: true)
            ]),
          thread(
            "t-invite", [inbox],
            [
              message(
                Self.sam, ago(hours: 1, days: 0), "Invitation: Design review @ Tue 14:00",
                text: """
                  Sam Okafor has invited you to Design review.

                  When: Tuesday 14:00–15:00
                  Where: Room 4B and video call

                  We'll walk through the new settings screens and the empty states. Bring questions!
                  """, unread: true,
                calendar: Self.inviteCalendar(
                  start: at(daysAhead: Self.daysUntil(weekday: 3, from: now), hour: 14),
                  now: now))
            ]),
          thread(
            "t-trip", [inbox, Self.travel],
            Self.tripPlanning.enumerated().map { index, line in
              let (sender, text) = line
              let back = Self.tripPlanning.count - index
              return message(
                sender, to: [Self.maya, Self.jordan, Self.elena, Self.me].filter { $0 != sender },
                ago(hours: back * 3, days: 1),
                index == 0 ? "Lisbon itinerary" : "Re: Lisbon itinerary",
                text: text, unread: index == Self.tripPlanning.count - 1)
            }),
          thread(
            "t-lease", [inbox, pinned],
            [
              message(
                Person(name: "Greenway Properties", email: "leasing@greenway.example"),
                ago(days: 2),
                "Lease renewal — signature needed",
                html: Self.letter(
                  """
                  <p>Dear Alex,</p>
                  <p>Your lease at 42 Linden Avenue, Apt 3 ends on the last day of next month. Please
                  review and sign the renewal by the 15th to keep your current rate.</p>
                  <p><a href="https://greenway.example/renew">Review and sign</a></p>
                  <p>Greenway Properties</p>
                  """))
            ]),
          thread(
            "t-flight", [inbox, pinned, Self.travel],
            [
              message(
                Person(name: "Skyline Air", email: "trips@skylineair.example"), ago(days: 5),
                "Your trip to Lisbon — itinerary",
                html: Self.letter(
                  """
                  <h2 style="margin:0 0 8px">Lisbon, here you come</h2>
                  <p>Confirmation <b>QX7P2L</b></p>
                  <table style="width:100%;border-collapse:collapse">
                  <tr><td style="padding:6px 0">Outbound</td><td>Fri 07:45 → 19:20</td></tr>
                  <tr><td style="padding:6px 0">Return</td><td>Sun 11:05 → 14:50</td></tr>
                  </table>
                  <p>Check in opens 24 hours before departure.</p>
                  """))
            ]),
          thread(
            "t-bank", [inbox, Self.updates],
            [
              message(
                Person(name: "Northwind Bank", email: "alerts@northwindbank.example"),
                ago(hours: 2),
                "Your November statement is ready",
                html: Self.letter(
                  "<p>Your statement for the account ending 4821 is ready to view.</p><p>Northwind Bank</p>"
                ),
                unread: true)
            ]),
          thread(
            "t-build", [inbox, Self.updates],
            [
              message(
                Person(name: "Relay CI", email: "builds@relayci.example"), ago(hours: 3),
                "Build passed: main #1824", text: "All 412 checks passed in 6m 12s.",
                html: Self.letter(
                  """
                  <p>All 412 checks passed in 6m 12s.</p>
                  <pre style="font-size:13px">\
                  ✓ lint      biome check --error-on-warnings ./web ./shared ./functions   0m 41s
                  ✓ unit      bun test --coverage --reporter=junit --timeout=20000         2m 08s
                  ✓ android   ./gradlew :core:test :app:testDebugUnitTest --build-cache    3m 23s
                  </pre>
                  """))
            ]),
          thread(
            "t-dentist", [inbox, Self.updates],
            [
              message(
                Person(name: "Bright Smile Dental", email: "hello@brightsmile.example"),
                ago(hours: 2, days: 1), "Appointment reminder: Thursday 09:30",
                text: "See you Thursday at 09:30 with Dr. Lin. Reply C to confirm.")
            ]),
          thread(
            "t-library", [inbox, Self.updates],
            [
              message(
                Person(name: "Riverside Library", email: "holds@riversidelib.example"),
                ago(days: 3),
                "Your hold is ready for pickup",
                text: "\"The Overstory\" is waiting for you at the front desk until next Monday.")
            ]),
          thread(
            "t-coffee", [inbox, Self.promotions],
            [
              message(
                Person(name: "Lumen Coffee", email: "news@lumencoffee.example"), ago(minutes: 35),
                "20% off single-origin beans this week",
                html: Self.letter(
                  """
                  <img src="https://img.lumencoffee.example/huila.jpg" width="560" height="280"
                  alt="Huila beans">
                  <h2 style="margin:0 0 8px">Fresh from Huila</h2>
                  <p>Our new Colombian lot tastes of red apple and panela. Take 20% off all
                  single-origin bags through Sunday with code <b>BLOOM20</b>.</p>
                  <p style="font-size:12px;color:#777">You get this because you signed up at
                  lumencoffee.example.</p>
                  """), unread: true,
                headers: [
                  GmailHeader(
                    name: "List-Unsubscribe",
                    value: "<https://lumencoffee.example/unsubscribe?u=4821>, "
                      + "<mailto:unsubscribe@lumencoffee.example?subject=unsubscribe>"),
                  GmailHeader(name: "List-Unsubscribe-Post", value: "List-Unsubscribe=One-Click"),
                ])
            ]),
          thread(
            "t-outfitters", [inbox, Self.promotions],
            [
              message(
                Person(name: "Trailhead Outfitters", email: "deals@trailhead.example"),
                ago(hours: 6, days: 1), "The winter sale starts now",
                html: Self.letter("<p>Down jackets, wool layers and boots, up to 40% off.</p>"))
            ]),
          thread(
            "t-restaurant", [inbox, Self.promotions],
            [
              message(
                Person(name: "Oak & Ember", email: "table@oakandember.example"), ago(days: 8),
                "A new tasting menu for the season",
                html: Self.letter(
                  "<p>Seven courses, built around what's at the market this month.</p>"))
            ]),
          thread(
            "t-social-photo", [inbox, Self.social],
            [
              message(
                Person(name: "Circlet", email: "notify@circlet.example"), ago(hours: 7, days: 1),
                "Ravi Patel commented on your photo",
                text: "Ravi Patel: \"That view! Which trail was this?\"")
            ]),
          thread(
            "t-social-group", [inbox, Self.social],
            [
              message(
                Person(name: "Elm Street Neighbors", email: "group@neighbors.example"),
                ago(days: 4),
                "Lost cat on Elm Street",
                text:
                  "Has anyone seen a gray tabby named Biscuit? Last seen near the park on Tuesday.")
            ]),
          thread(
            "t-shipped", [inbox, Self.purchases],
            [
              message(
                Person(name: "Parcelly", email: "orders@parcelly.example"), ago(hours: 9),
                "Your order #48213 has shipped",
                html: Self.letter(
                  "<p>Your ceramic pour-over set is on its way. Expected delivery: Wednesday.</p>"),
                unread: true)
            ]),
          thread(
            "t-receipt", [inbox, Self.purchases],
            [
              message(
                Person(name: "Corner Market", email: "receipts@cornermarket.example"), ago(days: 3),
                "Your receipt from Corner Market", text: "Total: $38.20. Thanks for shopping local!"
              )
            ]),
          thread(
            "t-hike", [inbox],
            [
              message(
                Self.elena, ago(hours: 3, days: 1), "Photos from the hike",
                text: """
                  Finally sorted through them — 84 photos, sorry in advance. The one at the ridge is \
                  my favorite. Link's in the shared album.

                  Same time next month?
                  """)
            ]),
          thread(
            "t-bike", [inbox],
            [
              message(
                Self.me, to: [Self.jordan], ago(hours: 2, days: 2), "Bike tune-up",
                text: "Do you still have the number for that repair shop?"),
              message(
                Self.jordan, ago(hours: 1, days: 1), "Re: Bike tune-up",
                text: "Yes — Spoke & Chain, ask for Ramona. Tell her I sent you."),
            ]),
          thread(
            "t-book", [inbox],
            [
              message(
                Self.hannah, to: [Self.me, Self.maya, Self.olivia], ago(days: 3), book,
                text:
                  "Votes are in: we're reading \"Tomorrow, and Tomorrow, and Tomorrow\". Meeting the 14th."
              ),
              message(
                Self.maya, to: [Self.hannah, Self.me, Self.olivia], ago(minutes: 50), "Re: \(book)",
                text: "Can we move it to the 15th? I'm away on the 14th. Happy to host instead.",
                unread: true, historyId: Self.wokenHistoryId, id: "m-book-reply"),
            ]),
          thread(
            "t-invoice", [inbox],
            [
              message(
                Self.marcus, ago(days: 4), invoice,
                text:
                  "Hi Alex, invoice 2024-117 lists 12 hours but the timesheet says 10. Which is right?"
                  + "\n\nOn Mon, Alex Morgan <\(Self.accountEmail)> wrote:\n> Invoice and timesheet "
                  + "for October attached.\n> Thanks!",
                attachments: Self.invoiceFiles),
              message(
                Self.me, to: [Self.marcus], ago(hours: 20), "Re: \(invoice)",
                text: "Good catch — it should be 10. I'll send a corrected copy\n\n-- \nAlex",
                draft: true, id: "message-draft-invoice"),
            ]),
          thread(
            "t-wedding", [inbox, Self.family],
            [
              message(
                Self.olivia, ago(days: 9), "Save the date!",
                html: Self.letter(
                  "<h2 style=\"margin:0 0 8px\">Olivia &amp; James</h2><p>June 7 · Napa Valley</p>"
                    + "<p>Formal invitation to follow.</p>"))
            ]),
          thread(
            "t-contract", [inbox],
            [
              message(
                Self.tomas, ago(days: 6), contract,
                text:
                  "Attached is v2 with your edits to section 4. Let me know if the indemnity clause reads right now."
              )
            ]),
          thread(
            "t-fitness", [inbox, Self.updates],
            [
              message(
                Person(name: "Fitly", email: "weekly@fitly.example"), ago(days: 7),
                "Your weekly summary",
                text: "4 workouts, 18 km run, and a new personal best on the 5k.")
            ]),
          thread(
            "t-taxes", [inbox],
            [
              message(
                Self.ben, ago(days: 2), taxes,
                text: "Here's the list of what I need from you before the end of the month."),
              message(
                Self.ben, ago(hours: 1), "Re: \(taxes)",
                text: "Small addition: last year's property tax receipt too. No rush.",
                unread: true,
                labels: [Self.updates], historyId: Self.skippedHistoryId, id: "m-taxes-reply"),
            ]),
          thread(
            "t-insurance", [inbox],
            [
              message(
                Person(name: "Harbor Mutual", email: "renewals@harbormutual.example"),
                ago(days: 10),
                "Your car insurance renews soon",
                text: "Your policy renews on the 1st. Review your coverage before then.")
            ]),
          thread(
            "t-welcome", [],
            [
              message(
                Self.nina, ago(days: 12), "Welcome to the team!",
                text: "So glad you're joining us. Your first week's schedule is below.")
            ]),
          thread(
            "t-gym", [Self.updates],
            [
              message(
                Person(name: "Northside Gym", email: "frontdesk@northsidegym.example"),
                ago(days: 11),
                "Holiday hours", text: "We close at 16:00 on the 24th and reopen on the 26th.")
            ]),
          thread(
            "t-spam", [SystemLabel.spam],
            [
              message(
                Person(name: "Prize Center", email: "winner@prize-center.example"), ago(days: 1),
                "You've won a luxury cruise!!!", text: "Claim now before it expires.")
            ]),
          thread(
            "t-packing", [],
            [
              message(
                Self.me, to: [Self.maya], ago(hours: 8), "Packing list for Lisbon",
                text: "Sunscreen, adapter, the good walking shoes…\n\n-- \nAlex", draft: true,
                id: "message-draft-packing")
            ]),
          // sent from the @hafa.cc address as is, though Maya has a key and Priya none.
          thread(
            "t-trail", [],
            [
              message(
                Self.maya, to: [DemoPgp.me], ago(days: 2), "Trail map for Sunday",
                text: "Could you send the trail map to Priya and me?\n\nMaya"),
              message(
                DemoPgp.me, to: [Self.maya, Self.priya], ago(days: 2), "Re: Trail map for Sunday",
                text: "Here it is: the loop starts at the north lot. 08:00 at the trailhead.",
                labels: [SystemLabel.sent],
                headers: [GmailHeader(name: Pgp.plainReasonHeader, value: "missing-keys")]),
            ]),
        ] + offerThreads
      labels = [
        MailLabel(
          id: Self.updates, name: "Updates", isSystem: true, color: nil, sidebar: true,
          bundle: true, icon: "info"),
        MailLabel(
          id: Self.promotions, name: "Promotions", isSystem: true, color: nil, sidebar: true,
          bundle: true, icon: "tag"),
        MailLabel(
          id: Self.social, name: "Social", isSystem: true, color: nil, sidebar: true, bundle: true,
          icon: "users"),
        MailLabel(
          id: Self.purchases, name: "Purchases", isSystem: false, color: "#16a765", sidebar: true,
          bundle: true, icon: "receipt"),
        MailLabel(
          id: Self.travel, name: "Travel", isSystem: false, color: "#4986e7", sidebar: true,
          bundle: false, icon: "plane"),
        MailLabel(
          id: "Label_lisbon", name: "Travel/Lisbon", isSystem: false, color: "#4986e7",
          sidebar: false, bundle: false, icon: nil),
        MailLabel(
          id: Self.family, name: "Family", isSystem: false, color: "#f691b2", sidebar: true,
          bundle: false, icon: nil),
      ]

      func local(_ date: Date) -> String { LocalTime.toIso(date.epochMs) }
      func todo(_ id: String, _ text: String, _ made: Date) -> Todo {
        TodoRules.newTodo(id: id, text: text, now: made.epochMs)
      }
      var library = todo("todo-library", "Renew _library_ card", ago(days: 2))
      library.snoozeUntil = local(at(daysAhead: Self.daysUntil(weekday: 7, from: now), hour: 9))
      var plants = todo(
        "todo-plants", "Water the plants\nCare guide: https://plants.example/care", ago(days: 1))
      plants.state = .done
      var recycling = todo("todo-recycling", "Take out the recycling", ago(days: 6))
      recycling.repeat = TodoRepeat(
        every: 1, unit: .week, weekday: 2, monthDay: 1, at: "07:30", anchor: "2026-01-06")
      recycling.snoozeUntil = local(
        at(daysAhead: Self.daysUntil(weekday: 3, from: now), hour: 7, minute: 30))
      var bikeShop = todo("todo-bike", "*Call* the bike shop about the tune-up", ago(days: 3))
      bikeShop.pinned = true
      let mondayMorning = at(daysAhead: Self.daysUntil(weekday: 2, from: now), hour: 8)
      account = AccountState(
        snoozes: [
          "t-taxes": ThreadSnoozeDoc(
            snoozeUntil: local(at(daysAhead: 1, hour: 8)), snoozeWatermark: Self.snoozeWatermark),
          "t-insurance": ThreadSnoozeDoc(
            snoozeUntil: local(now.addingTimeInterval(-2 * 3600)),
            snoozeWatermark: Self.snoozeWatermark),
          "t-book": ThreadSnoozeDoc(
            snoozeUntil: local(mondayMorning), snoozeWatermark: Self.snoozeWatermark),
        ],
        todos: [
          todo("todo-cleaning", "Pick up dry cleaning #errands", ago(minutes: 50)), library, plants,
          bikeShop, recycling,
        ],
        emailTodos: [
          "t-q4": LinkedTodos.newEmailTodo(
            threadId: "t-q4", text: "Leave comments by Friday", now: ago(minutes: 20).epochMs)
        ],
        outbox: [
          OutboxDoc(
            id: "outbox-contract", draftId: "draft-contract", from: Self.accountEmail,
            threadId: "t-contract", sendAt: at(daysAhead: 1, hour: 8).epochMs)
        ],
        settings: AccountSettings(
          signature: "Alex", imageSenders: ["deals@trailhead.example", "trips@skylineair.example"]),
        labelPrefs: [
          Self.purchases: .object(["icon": .string("receipt")]),
          Self.travel: .object(["bundle": .bool(false), "icon": .string("plane")]),
          Self.family: .object(["bundle": .bool(false)]),
        ],
        snoozeStats: Self.learned(
          now: now,
          picks: [
            (1, 8, 0), (1, 8, 0), (1, 8, 0), (0, 20, 0), (0, 20, 0), (1, 13, 0),
            (Self.daysUntil(weekday: 7, from: now), 9, 0),
            (Self.daysUntil(weekday: 2, from: now), 8, 0),
          ]),
        sendStats: Self.learned(now: now, picks: [(1, 8, 0), (1, 8, 0), (1, 9, 30)]))

      drafts = [
        "draft-invoice": Draft(
          draftId: "draft-invoice", threadId: "t-invoice", to: [Self.marcus],
          subject: "Re: \(invoice)",
          body: "Good catch — it should be 10. I'll send a corrected copy", signature: "Alex"),
        "draft-packing": Draft(
          draftId: "draft-packing", threadId: "t-packing", to: [Self.maya],
          subject: "Packing list for Lisbon", body: "Sunscreen, adapter, the good walking shoes…",
          signature: "Alex"),
        "draft-contract": Draft(
          draftId: "draft-contract", threadId: "t-contract", to: [Self.tomas],
          subject: "Re: \(contract)",
          body: "Thanks Tomás — section 4 reads well now. Happy to sign this version.",
          signature: "Alex",
          attachments: [
            DraftAttachment(
              filename: "Contract signed.pdf", mimeType: "application/pdf",
              data: Data(count: 182_400))
          ]),
      ]

      func added(_ id: String, _ threadId: String, _ labels: [String]) -> HistoryMessageChange {
        HistoryMessageChange(message: HistoryMessage(id: id, threadId: threadId, labelIds: labels))
      }
      history = [
        ScannedRecord(
          id: Self.wokenHistoryId,
          record: HistoryRecord(messagesAdded: [
            added("m-book-reply", "t-book", [SystemLabel.inbox, SystemLabel.unread])
          ])),
        ScannedRecord(
          id: Self.skippedHistoryId,
          record: HistoryRecord(messagesAdded: [
            added("m-taxes-reply", "t-taxes", [Self.updates, SystemLabel.unread])
          ])),
      ]
    }

    /// days from `now` to the next given weekday (Sunday 1 … Saturday 7), at least one.
    static func daysUntil(weekday: Int, from now: Date) -> Int {
      let today = Calendar.current.component(.weekday, from: now)
      let days = (weekday - today + 7) % 7
      return days == 0 ? 7 : days
    }

    /// the Lisbon trip thread's messages, oldest first: who wrote each and what it says.
    ///
    /// long enough that opening it folds the older read ones into one row.
    static let tripPlanning: [(Person, String)] = [
      (maya, "Flights are booked! Friday 07:45 out, Sunday 11:05 back. Who wants which day trip?"),
      (jordan, "Sintra for me. The palace and the gardens, if we start early."),
      (elena, "I'd love a day in Cascais. Beach, seafood, slow afternoon."),
      (me, "Both sound good. Sintra Saturday, Cascais Sunday morning before the flight?"),
      (maya, "Sunday is tight with an 11:05 flight. Maybe Cascais Friday evening instead?"),
      (jordan, "Friday evening works. The train from Cais do Sodré takes about 40 minutes."),
      (elena, "I'll book dinner in Cascais for 20:30 then. Any allergies?"),
      (me, "None here. I'll sort out the Sintra tickets tonight."),
      (maya, "Perfect. I made a shared list for packing and restaurants, link to follow."),
    ]

    /// a made-up iCalendar REQUEST from Sam to the demo account for an hour from `start`.
    static func inviteCalendar(start: Date, now: Date) -> String {
      let utc = DateFormatter()
      utc.locale = Locale(identifier: "en_US_POSIX")
      utc.timeZone = TimeZone(identifier: "UTC")
      utc.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
      return [
        "BEGIN:VCALENDAR", "PRODID:-//Demo//Calendar//EN", "VERSION:2.0", "METHOD:REQUEST",
        "BEGIN:VEVENT", "DTSTART:\(utc.string(from: start))",
        "DTEND:\(utc.string(from: start.addingTimeInterval(3600)))",
        "DTSTAMP:\(utc.string(from: now))",
        "ORGANIZER;CN=Sam Okafor:mailto:\(sam.email)", "UID:design-review-42@lattice.example",
        "ATTENDEE;CN=Alex Morgan;PARTSTAT=NEEDS-ACTION;RSVP=TRUE:mailto:\(accountEmail)",
        "ATTENDEE;CN=Priya Natarajan;PARTSTAT=ACCEPTED:mailto:\(priya.email)",
        "SEQUENCE:0", "SUMMARY:Design review", "LOCATION:Room 4B and video call",
        "STATUS:CONFIRMED", "END:VEVENT", "END:VCALENDAR",
      ].joined(separator: "\r\n") + "\r\n"
    }

    /// a newsletter-style HTML body around `content`.
    static func letter(_ content: String) -> String {
      """
      <div style="font-family:-apple-system,Helvetica,sans-serif;font-size:15px;line-height:1.5">\(content)</div>
      """
    }

    /// learned counts as if the user had picked these times (days ahead, hour, minute), one a day
    /// going back from `now`, then one time picked by hand for three days out.
    static func learned(now: Date, picks: [(days: Int, hour: Int, minute: Int)])
      -> SnoozeDevicePartition
    {
      let calendar = Calendar.current
      var partition = SnoozeSuggest.emptyPartition("demo")
      for (index, pick) in picks.enumerated() {
        let pickedAt = now.addingTimeInterval(-TimeInterval((picks.count - index) * 86_400))
        let day = calendar.date(byAdding: .day, value: pick.days, to: pickedAt) ?? pickedAt
        let target =
          calendar.date(bySettingHour: pick.hour, minute: pick.minute, second: 0, of: day) ?? day
        partition =
          SnoozeSuggest.commit(partition, pickedAt.epochMs, target.epochMs, .suggestion).next
      }
      let customDay = calendar.date(byAdding: .day, value: 3, to: now) ?? now
      let custom =
        calendar.date(bySettingHour: 15, minute: 30, second: 0, of: customDay) ?? customDay
      return SnoozeSuggest.commit(
        partition, now.addingTimeInterval(-3600).epochMs, custom.epochMs, .custom
      ).next
    }

    /// a Gmail message as the API returns one: its headers, and its text and HTML as
    /// multipart/alternative parts.
    static func gmailMessage(_ message: DemoMessage, threadId: String, labels: Set<String>)
      -> GmailMessage
    {
      func named(_ person: Person) -> String {
        person.name.isEmpty ? person.email : "\(person.name) <\(person.email)>"
      }
      var headers = [
        GmailHeader(name: "From", value: named(message.from)),
        GmailHeader(name: "To", value: message.to.map(named).joined(separator: ", ")),
        GmailHeader(name: "Subject", value: message.subject),
        GmailHeader(name: "Message-ID", value: "<\(message.id)@demo.example>"),
      ]
      if !message.cc.isEmpty {
        headers.append(
          GmailHeader(name: "Cc", value: message.cc.map(named).joined(separator: ", ")))
      }
      let text = message.text ?? message.html.map(GmailReading.plainText) ?? ""
      var parts = [part("text/plain", text)]
      if let html = message.html { parts.append(part("text/html", html)) }
      if let calendar = message.calendar { parts.append(part("text/calendar", calendar)) }
      headers += message.extraHeaders
      let snippet = text.split(whereSeparator: \.isNewline).joined(separator: " ")
      var payload = GmailMessagePart(
        partId: "", mimeType: "multipart/alternative", headers: headers, parts: parts)
      if !message.attachments.isEmpty {
        payload.headers = nil
        payload.partId = "0"
        let files = message.attachments.enumerated().map { index, file in
          GmailMessagePart(
            partId: "\(index + 1)", mimeType: file.mimeType, filename: file.filename,
            headers: [GmailHeader(name: "Content-Disposition", value: "attachment")],
            body: GmailPartBody(
              size: Int64(file.data.count), data: MimeEncoding.base64Url(Array(file.data))))
        }
        payload = GmailMessagePart(
          partId: "", mimeType: "multipart/mixed", headers: headers, parts: [payload] + files)
      }
      return GmailMessage(
        id: message.id, threadId: threadId, labelIds: labels.sorted(),
        snippet: String(snippet.prefix(140)), historyId: message.historyId,
        internalDate: String(message.date.epochMs), payload: payload)
    }

    /// the invoice thread's files: a one-page PDF, a picture and a text file.
    static let invoiceFiles: [DemoFile] = [
      DemoFile(filename: "Invoice 2024-117.pdf", mimeType: "application/pdf", data: invoicePdf()),
      DemoFile(filename: "Timesheet.png", mimeType: "image/png", data: timesheetPng()),
      DemoFile(
        filename: "Notes.txt", mimeType: "text/plain",
        data: Data("October: 10 hours, design review and fixes.".utf8)),
    ]

    // draws a made-up invoice page: a header band and lines of "text".
    private static func drawInvoice(_ context: CGContext, width: CGFloat, height: CGFloat) {
      context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      context.setFillColor(CGColor(red: 0.18, green: 0.42, blue: 0.33, alpha: 1))
      context.fill(CGRect(x: 0, y: height - 90, width: width, height: 90))
      context.setFillColor(CGColor(red: 0.8, green: 0.8, blue: 0.8, alpha: 1))
      for line in 0..<14 {
        let lineWidth = line % 3 == 2 ? width * 0.45 : width * 0.8
        context.fill(
          CGRect(x: 48, y: height - 140 - CGFloat(line) * 28, width: lineWidth, height: 10))
      }
    }

    private static func invoicePdf() -> Data {
      let data = NSMutableData()
      var box = CGRect(x: 0, y: 0, width: 612, height: 792)
      guard let consumer = CGDataConsumer(data: data as CFMutableData),
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)
      else { return Data() }
      context.beginPDFPage(nil)
      drawInvoice(context, width: box.width, height: box.height)
      context.endPDFPage()
      context.closePDF()
      return data as Data
    }

    private static func timesheetPng() -> Data {
      let width = 640
      let height = 400
      guard
        let context = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return Data() }
      context.setFillColor(CGColor(red: 0.96, green: 0.94, blue: 0.9, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      let hours: [CGFloat] = [2, 1.5, 3, 0, 2.5, 1]
      context.setFillColor(CGColor(red: 0.85, green: 0.55, blue: 0.2, alpha: 1))
      for (day, value) in hours.enumerated() {
        context.fill(CGRect(x: 60 + CGFloat(day) * 90, y: 40, width: 50, height: value * 90))
      }
      let data = NSMutableData()
      guard let image = context.makeImage(),
        let destination = CGImageDestinationCreateWithData(
          data as CFMutableData, UTType.png.identifier as CFString, 1, nil)
      else { return Data() }
      CGImageDestinationAddImage(destination, image, nil)
      CGImageDestinationFinalize(destination)
      return data as Data
    }

    /// a body part of `type` holding `content`, base64url as Gmail returns it.
    static func part(_ type: String, _ content: String) -> GmailMessagePart {
      GmailMessagePart(
        mimeType: type, filename: "",
        headers: [GmailHeader(name: "Content-Type", value: "\(type); charset=UTF-8")],
        body: GmailPartBody(
          size: Int64(content.utf8.count),
          data: MimeEncoding.base64Url(MimeEncoding.utf8(content))))
    }
  }
#endif
