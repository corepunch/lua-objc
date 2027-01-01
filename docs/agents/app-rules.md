## Non-negotiable project rules

- **No backwards compatibility, ever.** When the right design is found, move
  to it completely. Delete old paths, old names, and old files — do not leave
  shims, aliases, or forwarding stubs behind. A clean break is always preferred
  over a compatibility layer. Callers update in the same commit.
  The project is work in progress: this covers persisted data too. Saved
  games, settings, documents and caches carry no format versions, migrations,
  upgrade paths, or handling for data written by an older build or an older
  story. When a format or a story changes, old data may simply stop loading
  or replay differently; do not write code to detect, repair or preserve it.
- **Views are etlua only, without exception.** Screens and reusable
  components are `.etlua` templates composed with `partial()`. Controllers
  must never construct view trees, create layout containers, or assemble UI in
  controller code. Controllers prepare plain data, render templates, retain
  template refs, and bind actions only. If a view needs a new visual branch,
  add or update an `.etlua` template; do not add a controller-side view
  builder, helper, or fallback path.
  Application controllers must not call `ns` view constructors such as
  `ns.VStack`, `ns.Text`, `ns.List`, or `ns.Button`. The XML renderer is the
  sole application-layer caller that maps template tags to platform view
  constructors. A new tag an app needs is an etlua template in its
  `components/` folder (see [docs/components.md](../components.md)); the
  Lua module beside it computes template data and never touches `ns`. The
  app entry point/controller may create `ns.Window` only.
  Only the app entry point (`init.lua` or the `App` object) creates an
  `ns.Window`. A component that creates a window is wrong.
- **Product apps live in `apps/<appname>/`, demos in `demo/<name>/`, and test
  apps in `test/<name>/`.** Each has its own folder with `init.lua` as the
  entry point. Flat app files are
  forbidden. There are no forwarding shims.
- **Improve the framework, never patch around it in apps.** If a UI API is missing
  or behaves unlike its SwiftUI counterpart, fix the shared framework and add
  regression coverage. Do not hide layout or control defects with app-specific hacks.
- **Laravel/PHP-style composition.** Break growing controllers and models into
  focused controllers, domain models, and injected services in `controllers/`,
  `models/`, and `services/`. Each must be independently testable; the root
  controller coordinates them. See [ARCHITECTURE.md](../../ARCHITECTURE.md#app-layer).
- **Pages are requests.** A page is a route and a view: the framework asks the
  route for `data(state)` and renders the etlua view with it; an action in the view
  is a method of the route, followed by the same request again. No bindings, no
  notifications, no controller that copies model values into views. Pages that
  differ by an argument are one route reading `self.params` from their `<Page>`
  (`route="workflow" workflow="music"`), never a class per page. Constants live
  in `resources.xml` or a `<Resources>` element (`@name`), not in Lua tables at the
  top of a template. Write a controller class only to coordinate (sheets,
  confirmation, batch flows). See [docs/data-driven.md](../data-driven.md).
- **Models are Lapis models.** A model is one table of the app's store:
  `local Files, File = Model:extend("files", {...})`, class methods for queries
  (`Files:find`, `Files:select`), row methods for rows, `constraints` for
  validation (`lua/data/model.lua`). The store is plain Lua data an app binds
  (`Store.lua`); models read the bound store and never take it as an argument.
  Few models, one per kind of row; a table computed from other tables is a
  model too (`source`), as a database view is. Only models read the store:
  a helper is pure and computes over the rows and values it is given, IO is
  a service, shared action code a flow (`Flow:extend`, `self:flow(name)`).
  A store is bound where code enters a window: the page controller for a
  page's actions, the root controller for its own methods and menu commands,
  `Model.bound` for a service's callbacks. Nothing else calls `Model.bind`.
- **Laravel-style MVC.** Models own domain queries, validation, and mutations;
  controllers coordinate model calls, navigation, and callbacks; etlua views
  own presentation. Models never depend on `ns` or native widgets. Inject
  focused services for IO/runtime integration; keep controller actions thin.
- **MVC folder layout inside each app:**
  ```
  apps/<app>/, demo/<name>/, or test/<name>/
    init.lua       ← requires and returns Controller class (framework instantiates)
    Model.lua      ← a small app's data, queries, mutations
    Controller.lua ← wires model → views, owns actions
    Store.lua      ← the store's seed: the tables the models read
    models/        ← Lapis models (Model:extend), stored or computed; every file is one
    routes.lua     ← the app's pages by route name; may gather pages/*.lua
    pages/         ← route files, one per page or small group; no AppKit
    flows/         ← action code several pages share (Flow:extend)
    helpers/       ← pure computation and formatting over rows given as arguments:
                     no store, no model, no service, no file
    services/      ← injected IO and runtime integration
    controllers/   ← coordination only (sheets, navigation, commands); with the
                     root controller and services, the only code that touches `ns`
    views/         ← etlua templates only, sorted like a web frontend:
      layouts/       app shell (window, sidebar, content frame)
      pages/         one template per screen
      sections/      large blocks a page composes (hero, decision, details)
      components/    small reusable partials (header, button row, tile)
      sheets/        modal dialogs and popovers
      (a folder per other kind, e.g. topics/; no loose files in views/)
      view names are paths under views/ ("pages/Overview"); partials resolve
      relative to the including template: partial("../components/X.etlua")
    components/    ← optional etlua components: new tags used by the views
    app.xml        ← optional manifest: sections and pages, each naming its route
    resources.xml  ← optional XML constants, referenced as `@name`
  ```
  A small app is init.lua, Model.lua, Controller.lua and views/; it grows into
  the folders above. init.lua never self-starts. It returns the class; the
  framework calls `class.new():createWindow()`. A manifest app (`app.xml`) has
  no `Controller.lua`: `init.lua` returns
  `require("data.app").launcher("<app>/app.xml")` and the framework builds the
  window, sidebar, menu and a generic controller per page from `routes.lua`.
- **Files, long jobs and errors.** Code that opens a file (a journal, a cache) is a
  service, never a model or a helper. A scan, export or save is owned by a service.
  Branch on an error's `code`, never on its text.
  See [what goes where](application-architecture.md#what-goes-where).
- **XML templates are cross-platform.** View XML files live in `views/` and
  use the tag vocabulary in `lua/ui/xml.lua` (`<Label>`, `<VStack>`, `<Button>`,
  etc.). The platform module (`ns`) is injected by the caller; the same XML
  file renders NSTextField on AppKit and UILabel on UIKit without conditionals.
  To extend the vocabulary, add one entry to `xml.registry`.
- **etlua is the only template engine.** It is vendored at
  `lua/vendor/etlua` (git submodule). Import with `require("etlua")`. Do not
  add Mustache, Handlebars, or any other template dependency.
