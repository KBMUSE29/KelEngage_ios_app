import Foundation

/// Every step a person has to do by hand to set Kel Engage up (Kel, 2027-01-01), shown in Settings › Setup Guide: to do them
/// again on a new phone or server, and to see what a buyer would need. **Anything new that needs a manual step gets one here.**
/// Names of secrets only, never a value: this repo is public, and the app has no field for them.
struct SetupGuide: Identifiable, Equatable {
    /// Who does it. `phone` and `home` are what someone who buys the app would do; the rest is run once by whoever owns the server and the app.
    enum Part: String, CaseIterable {
        case phone = "On Each iPhone", home = "Your Home", server = "Your Server", extras = "Optional Extras", release = "App Updates"
        var note: String {
            switch self {
            case .phone: "For every new iPhone."
            case .home: "Only the ones you want."
            case .server: "Once for each server."
            case .extras: "Once for each server. Each one is off until it's set up. Everything else works without it."
            case .release: "For whoever puts out new versions."
            }
        }
        var isForEveryone: Bool { self == .phone || self == .home }
    }
    struct Step: Identifiable, Equatable {
        /// Kept when the words change, so a tick stays with its step.
        let id: String, text: String
        var link: Link?
        /// Something to copy and paste elsewhere.
        var copy: [String] = []
    }
    struct Link: Equatable { let title: String, url: String }

    let id: String, title: String, icon: String, part: Part, why: String
    var steps: [Step]
    /// What to know before starting: costs, limits, what's still being built.
    var note: String?
    /// Part of this isn't in the app yet. The list says so, and `note` says what.
    var isBeingBuilt = false

    static let repo = "https://github.com/KBMUSE29/KelEngage"
    private static let secrets = Link(title: "Add a Secret in GitHub", url: repo + "/settings/secrets/actions/new")
    private static let deploy = Step(id: "deploy", text: "Run the companion workflow in GitHub, so the server picks up the new keys. It should end with a green check.",
                                     link: .init(title: "Open the Workflow", url: repo + "/actions/workflows/companion.yml"))
    private static func secret(_ names: String..., text: String) -> Step { Step(id: "secrets", text: text, link: secrets, copy: names) }

    /// - Parameter server: the Companion's address, once this iPhone has one.
    static func all(server: String, bundleID: String) -> [SetupGuide] {
        var base = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        let known = !base.isEmpty
        return [
            .init(id: "connect", title: "Connect This iPhone", icon: "iphone", part: .phone,
                  why: "Gives this iPhone its own key, so a lost phone can be shut out without changing anything else.", steps: [
                    .init(id: "address", text: "In Settings › Kel Engage Companion, enter your server's address."),
                    .init(id: "code", text: "On the work page, tap Devices, then Pair a device. It shows a 6-digit code.", link: known ? .init(title: "Open the Work Page", url: base) : nil),
                    .init(id: "pair", text: "Enter the code in Settings › Kel Engage Companion within 5 minutes, then tap Pair."),
                    .init(id: "allow", text: "In Kel Engage on the web, open Settings › App › Devices that can open it, and tap Allow next to this iPhone. Your lists then show here."),
                    .init(id: "soul", text: "To see Soul here too, turn it on for this iPhone under Devices on the work page."),
                  ]),
            .init(id: "allow", title: "Health, Calendar and Notifications", icon: "checkmark.shield", part: .phone,
                  why: "iOS asks you once for each of these. Kel Engage only reads Health and never writes to it.", steps: [
                    .init(id: "health", text: "Allow Health when Kel Engage asks. To check later, open the Health app, tap your picture, then Apps › Kel Engage."),
                    .init(id: "calendar", text: "In Settings › Calendar & Reminders, turn on what you want, and leave any work calendar unchecked."),
                    .init(id: "notices", text: "In Settings › Notifications, turn on the ones you want."),
                    .init(id: "heart", text: "In Settings › Heart-Rate Zones, copy your resting and maximum from the Watch app › Workout › Heart Rate."),
                  ]),
            .init(id: "watch", title: "Apple Watch", icon: "applewatch", part: .phone, why: "Puts Engage on your watch.", steps: [
                    .init(id: "install", text: "With the watch unlocked and nearby, open the Watch app on the iPhone, scroll to Available Apps, and tap Install next to Engage."),
                    .init(id: "pair", text: "On the work page, tap Devices, then Pair a device, and enter the new code on the watch.", link: known ? .init(title: "Open the Work Page", url: base) : nil),
                    .init(id: "face", text: "To add it to a watch face, touch and hold the face, tap Edit, and pick an Engage complication."),
                  ]),
            .init(id: "google", title: "Google Drive for Your Journal", icon: "folder", part: .phone,
                  why: "Saves journal entries from this iPhone to your own Drive.", steps: [
                    .init(id: "signin", text: "In Settings › Google Drive, paste the client ID if it's empty, then sign in. Google may warn that it hasn't checked the app."),
                  ], note: "The client ID comes from Google Sign-In, under Your Server. It's the same one on every iPhone."),
            .init(id: "cart", title: "Kroger Cart", icon: "cart", part: .phone,
                  why: "Finds your groceries at your store and puts the ones you pick in your Kroger cart. It never buys anything. King Soopers uses the same account.", steps: [
                    .init(id: "signin", text: "In Groceries, connect your Kroger account and pick your store."),
                  ], note: "Needs Kroger Keys, under Optional Extras, on your server first."),

            .init(id: "homelist", title: "The Home List", icon: "house", part: .home,
                  why: "House jobs, and who has each one. The others at home use Apple's Reminders, so they don't need this app.", steps: [
                    .init(id: "lists", text: "In Apple's Reminders, make one list for jobs nobody has yet, and one for each adult."),
                    .init(id: "share", text: "Share every list with the other adults. Only you can do this: apps can't share a list."),
                    .init(id: "accept", text: "Have each person open the invitation and accept it. They need an iPhone or iPad."),
                    .init(id: "check", text: "Add a job to each list, and check that it shows up on the other phones."),
                  ], note: "Kel Engage doesn't show these lists yet, so you can wait with this.", isBeingBuilt: true),
            .init(id: "kids", title: "Chores on a Child's iPad", icon: "checklist", part: .home,
                  why: "A separate app with one big picture for each chore. It can't open anything else from Kel Engage.", steps: [
                    .init(id: "family", text: "Set up Family Sharing, and give each child their own Apple Account in it.", link: .init(title: "Family Sharing", url: "https://support.apple.com/en-us/108380")),
                    .init(id: "account", text: "Sign the iPad in with the child's account, and update iPadOS."),
                    .init(id: "id", text: "Connect the iPad to a Mac, open it in Finder, and click the line under its name until it shows the UDID. Copy it."),
                    .init(id: "register", text: "Register the iPad with that UDID in your Apple developer account. Apple doesn't allow TestFlight for children under 13.", link: .init(title: "Apple Developer Devices", url: "https://developer.apple.com/account/resources/devices/list")),
                  ], note: "The chores app isn't built yet. Blocking games until chores are done comes later, and needs Apple's permission first.", isBeingBuilt: true),
            .init(id: "camera", title: "Outdoor Camera", icon: "video", part: .home,
                  why: "Tells you when someone is at the door, through the camera's own app.", steps: [
                    .init(id: "charge", text: "Charge the camera fully, and put in a memory card if it takes one."),
                    .init(id: "app", text: "Set it up in its maker's app, with a password you use nowhere else and two-factor sign-in if it's offered."),
                    .init(id: "wifi", text: "Before drilling, hold the camera where it will go and check its Wi-Fi signal and picture."),
                    .init(id: "power", text: "If it has a solar panel, put the panel where it gets direct sun, in winter too."),
                    .init(id: "aim", text: "Aim it at the door and the walk. Look at the picture in daylight and after dark."),
                    .init(id: "alerts", text: "Turn on person alerts in its app, then walk up to the door to test them."),
                    .init(id: "trial", text: "Use it for a few days, and note what it misses."),
                  ], note: "Its alerts work right away in the maker's app. Kel Engage can't show them yet."),
            .init(id: "sensors", title: "Doors, Leaks and Locks", icon: "sensor", part: .home,
                  why: "Sensors notice a door that opens at night, opens while you're out or is left open, and a water leak.", steps: [
                    .init(id: "model", text: "Write down the brand and model of each sensor and lock. Check that they can connect before you buy batteries or more sensors."),
                    .init(id: "battery", text: "Put in new batteries, and set each one up in its maker's app."),
                    .init(id: "name", text: "Name each one after its place, such as Back Door or Under the Sink."),
                    .init(id: "test", text: "Open each door, and touch each leak sensor with a damp cloth. Check that its app notices."),
                  ], note: "Kel Engage can't read these yet. Smoke and CO alarms stay separate: they must sound by themselves, so never rely on this app for them.", isBeingBuilt: true),

            .init(id: "server", title: "Server and Keys", icon: "server.rack", part: .server,
                  why: "The Companion keeps your lists in sync between the web, iPhone and watch. It runs on Cloudflare, and GitHub puts it there.", steps: [
                    .init(id: "account", text: "Make a Cloudflare account, and note its account ID.", link: .init(title: "Cloudflare", url: "https://dash.cloudflare.com/sign-up")),
                    .init(id: "token", text: "Create an API token there from the template Edit Cloudflare Workers.", link: .init(title: "Cloudflare API Tokens", url: "https://dash.cloudflare.com/profile/api-tokens")),
                    .init(id: "keys", text: "In your password manager, make two different random keys of 24 or more characters: one for the work page, one for the store."),
                    secret("CLOUDFLARE_API_TOKEN", "CLOUDFLARE_ACCOUNT_ID", "COMPANION_KEY", "STORE_KEY", text: "Add all four to GitHub under these names. COMPANION_KEY is the work page's, and STORE_KEY is the store's."),
                    deploy,
                    .init(id: "address", text: "The workflow's summary shows your server's address. Use it in Connect This iPhone."),
                  ]),
            .init(id: "claude", title: "Claude Connectors", icon: "bubble.left.and.text.bubble.right", part: .server,
                  why: "Lets Claude and Kel Engage on the web reach your server.", steps: [
                    .init(id: "companion", text: "In Claude's settings, under Connectors, add a custom connector named Kel Engage Companion. Its address is the one below with your work page key added to the end.",
                          link: .init(title: "Claude Connectors", url: "https://claude.ai/settings/connectors"), copy: known ? [base + "/mcp/"] : []),
                    .init(id: "store", text: "Add a second one named Kel Engage Store: the same address, with the store key at the end."),
                    .init(id: "open", text: "Open Kel Engage on the web, and allow each connector the first time it asks."),
                  ], note: "These addresses contain your keys. Enter them only in Claude's settings, never in a chat."),
            .init(id: "googleproject", title: "Google Sign-In", icon: "person.badge.key", part: .server,
                  why: "Lets iPhones sign in to Google Drive for the journal.", steps: [
                    .init(id: "project", text: "Make a project in Google Cloud. Any name works.", link: .init(title: "New Google Cloud Project", url: "https://console.cloud.google.com/projectcreate")),
                    .init(id: "drive", text: "Turn on the Google Drive API for it.", link: .init(title: "Google Drive API", url: "https://console.cloud.google.com/apis/library/drive.googleapis.com")),
                    .init(id: "docs", text: "Turn on the Google Docs API too.", link: .init(title: "Google Docs API", url: "https://console.cloud.google.com/apis/library/docs.googleapis.com")),
                    .init(id: "consent", text: "Fill in the sign-in screen's app name and email, and choose External.", link: .init(title: "Google Sign-In Setup", url: "https://console.cloud.google.com/auth/overview")),
                    .init(id: "publish", text: "Under Audience, publish the app so it says In production. In Testing, Google signs you out every 7 days.", link: .init(title: "Audience", url: "https://console.cloud.google.com/auth/audience")),
                    .init(id: "client", text: "Under Clients, create one of type iOS with this bundle ID.", link: .init(title: "Clients", url: "https://console.cloud.google.com/auth/clients"), copy: [bundleID]),
                    .init(id: "copy", text: "Copy its client ID. Each iPhone needs it in Settings › Google Drive."),
                  ]),

            .init(id: "plaid", title: "Budget: Bank Connection", icon: "creditcard", part: .extras,
                  why: "Plaid connects your bank and card accounts, so charges come in by themselves.", steps: [
                    .init(id: "account", text: "Create a Plaid account, and confirm your email.", link: .init(title: "Plaid Sign-Up", url: "https://dashboard.plaid.com/signup")),
                    .init(id: "twofactor", text: "Turn on two-factor sign-in, and keep the recovery code in your password manager.", link: .init(title: "Plaid Security", url: "https://dashboard.plaid.com/personal/security")),
                    .init(id: "keys", text: "Open Plaid's keys page for your client ID and Sandbox secret. Leave the Production secret there for now.", link: .init(title: "Plaid Keys", url: "https://dashboard.plaid.com/developers/keys")),
                    secret("PLAID_CLIENT_ID", "PLAID_SECRET_SANDBOX", text: "Add both to GitHub under these names."),
                    .init(id: "tell", text: "Tell Claude they're added. Claude then tests with a pretend bank."),
                    .init(id: "trial", text: "Before connecting a real bank, apply for Plaid's free Trial plan. It checks who you are. Look for an end date in its terms.", link: .init(title: "Plaid Trial Plan", url: "https://dashboard.plaid.com/trial-plan")),
                  ], note: "Budget runs only on the test server so far. No real bank can be connected yet.", isBeingBuilt: true),
            .init(id: "estimates", title: "AI Meal Estimates", icon: "fork.knife", part: .extras,
                  why: "Estimates a meal's calories from your words or a photo. Claude's API is paid for by use, separately from a Claude subscription.", steps: [
                    .init(id: "limit", text: "In the Claude Console, add credit and set a monthly spending limit.", link: .init(title: "Claude Console Limits", url: "https://platform.claude.com/settings/limits")),
                    .init(id: "key", text: "Create an API key.", link: .init(title: "Claude API Keys", url: "https://platform.claude.com/settings/keys")),
                    secret("ANTHROPIC_API_KEY", text: "Add it to GitHub under this name."), deploy,
                  ]),
            .init(id: "kroger", title: "Kroger Keys", icon: "cart.badge.plus", part: .extras,
                  why: "Lets iPhones use the Kroger cart.", steps: [
                    .init(id: "app", text: "Make a Kroger developer account, and register a Production app with the Products, Locations and Cart APIs." + (known ? " Use this as its redirect address." : " Its redirect address is your server's address followed by /kroger/callback."),
                          link: .init(title: "Kroger Developer Apps", url: "https://developer.kroger.com/manage/apps"), copy: known ? [base + "/kroger/callback"] : []),
                    .init(id: "keep", text: "Save the client ID and secret in your password manager straight away. Kroger may show the secret only once."),
                    secret("KROGER_CLIENT_ID", "KROGER_CLIENT_SECRET", text: "Add both to GitHub under these names."), deploy,
                  ]),
            .init(id: "food", title: "Better Food Search", icon: "magnifyingglass", part: .extras,
                  why: "Adds the US government's food database to food search. It's free.", steps: [
                    .init(id: "key", text: "Ask for a FoodData Central key. It comes by email.", link: .init(title: "FoodData Central Key", url: "https://fdc.nal.usda.gov/api-key-signup")),
                    secret("USDA_FDC_API_KEY", text: "Add it to GitHub under this name."), deploy,
                  ]),

            .init(id: "testflight", title: "Apple and TestFlight", icon: "airplane", part: .release,
                  why: "Puts new versions on your iPhone and watch without a cable.", steps: [
                    .init(id: "program", text: "Join the Apple Developer Program. It's paid yearly, and approval can take a couple of days.", link: .init(title: "Apple Developer Program", url: "https://developer.apple.com/programs/")),
                    .init(id: "key", text: "In App Store Connect, under Users and Access › Integrations, create an API key and download its file. Apple lets you download it only once.", link: .init(title: "App Store Connect Keys", url: "https://appstoreconnect.apple.com/access/integrations/api")),
                    .init(id: "mac", text: "On the Mac that builds the app, put the key's file in the folder ~/.appstoreconnect/private_keys, and its two IDs in the file ~/.appstoreconnect/kelengage.env. Never put them in the project."),
                    .init(id: "install", text: "On the iPhone, install TestFlight, accept the invitation, and turn on Automatic Updates.", link: .init(title: "TestFlight", url: "https://apps.apple.com/app/testflight/id899247664")),
                  ]),
            .init(id: "store", title: "Selling on the App Store", icon: "storefront", part: .release,
                  why: "What has to be settled before anyone else can buy Kel Engage.", steps: [
                    .init(id: "server", text: "Decide where buyers' data is kept. Today each server belongs to one person, who sets it up by hand."),
                    .init(id: "partners", text: "Check the terms for other people's use with Google, Plaid, Kroger and Claude. Today's keys are for your own use."),
                    .init(id: "rules", text: "Read Apple's review rules, above all those on health, money and children.", link: .init(title: "App Review Guidelines", url: "https://developer.apple.com/app-store/review/guidelines/")),
                    .init(id: "policy", text: "Publish a privacy policy on a web page of your own. Apple asks for its address."),
                    .init(id: "privacy", text: "Answer Apple's privacy questions for everything the app and its server collect.", link: .init(title: "App Privacy Details", url: "https://developer.apple.com/app-store/app-privacy-details/")),
                    .init(id: "business", text: "To charge for it, accept the Paid Apps Agreement and add your bank and tax details.", link: .init(title: "App Store Connect Business", url: "https://appstoreconnect.apple.com/business")),
                    .init(id: "family", text: "For blocking games until chores are done, ask Apple for the Family Controls permission. Allow a few weeks.", link: .init(title: "Family Controls", url: "https://developer.apple.com/documentation/xcode/configuring-family-controls")),
                    .init(id: "reviewer", text: "Prepare a server with made-up data, and a way for Apple's reviewers to sign in to it."),
                  ], note: "Not ready to sell yet: the first step is the big one. This list is a start, not legal advice.", isBeingBuilt: true),
        ]
    }

    /// The ticks, kept on this iPhone only.
    static let storageKey = "setupStepsDone"
    static func done(_ stored: String) -> Set<String> { Set(stored.split(separator: " ").map(String.init)) }
    static func stored(_ done: Set<String>) -> String { done.sorted().joined(separator: " ") }
    func key(_ step: Step) -> String { id + "/" + step.id }
    func doneCount(_ done: Set<String>) -> Int { steps.count { done.contains(key($0)) } }
    func cleared(from done: Set<String>) -> Set<String> { done.subtracting(steps.map(key)) }
}
