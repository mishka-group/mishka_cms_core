# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Dev.LocalhostPages do
  @moduledoc """
  The dev showcase: what `localhost` answers on top of the starter site every seeded site gets.

  One module per site, because a page here names THIS site's components and THIS site's hooks by
  name and a list shared between sites cannot. `MishkaCmsCore.Dev.Seeds` picks the module out of
  `@site_configs`; `MishkaCmsCore.Install.StarterContent` has already written the home page a
  production install writes, which `/` is on this site too, and from
  `MishkaCmsCore.Dev.StarterPages` the about, contact and privacy pages these link back to.

  The first of the pages below is the showcase, at `/:lang/showcase`: the page that used to stand at
  `/` in dev, now that `/` is the home a first install writes. The header links to it beside the
  demos.

  Between them the pages below use every part of a runtime page a developer has to be able to see
  working: the UI kit's interactive components, a page form with uploads, page events and infos,
  `pb:say`, a site JS hook and a global one, a `:param` capture, a `*rest` capture, a page that is
  switched off, and the `/:lang` path mode every address here is written in.
  """

  @nav [
    {"Showcase", "/showcase"},
    {"Pricing", "/pricing"},
    {"Gallery", "/gallery"},
    {"Messages", "/messages"}
  ]

  @doc "The header links the layout is built with — see `MishkaCmsCore.Install.StarterContent`."
  @spec nav() :: [{String.t(), String.t()}]
  def nav, do: @nav

  @doc """
  The pages, as `MishkaCmsCore.Runtime.PageProvision` definitions.

  `pictures` is `MishkaCmsCore.Dev.SeedMedia.images/1` for this site, which these pages do not use —
  every site's module is asked the same question and `MishkaCmsCore.Dev.SiteAPages` answers it with
  faces from the library.
  """
  @spec pages(%{atom() => [String.t()]}) :: [map()]
  def pages(_pictures) do
    [
      showcase(),
      pricing(),
      gallery(),
      messages(),
      forms(),
      upload(),
      feature(),
      handbook(),
      terms(),
      coming_soon(),
      no_language()
    ]
  end

  @doc """
  The about page this site answers `/:lang/about` with, in place of the plain one
  `MishkaCmsCore.Dev.StarterPages` writes: the same page, plus a container hidden from visitors (`MishkaCmsCore.Runtime.Authoring.Visibility`) holding
  components and containers of its own — what the builder's Hide from visitors looks like when it
  opens, and what the live page leaves out.
  """
  @spec about() :: String.t()
  def about do
    ~S"""
    <article class="rounded-card border border-line bg-white p-8">
      <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">
        About localhost
      </h1>
      <p class="mt-4 text-[15px] leading-relaxed text-ink-soft">
        This page is here so you have something to edit. Replace it with who you are, what you
        make and why somebody should read on.
      </p>
      <dl class="mt-8 grid gap-5 sm:grid-cols-3">
        <div :for={
          {term, detail} <- [
            {"Runs on", "Elixir, Phoenix and the Ash Framework"},
            {"Edited in", "The page builder, on this same site"},
            {"Published", "When you say so, and not before"}
          ]
        }>
          <dt class="text-[11.5px] font-bold uppercase tracking-[0.14em] text-muted">{term}</dt>
          <dd class="mt-1 text-[13.5px] text-ink">{detail}</dd>
        </div>
      </dl>
      <div
        data-pb-hidden
        id="about-team"
        class="mt-8 rounded-card border border-dashed border-line p-6"
      >
        <p class="text-[12px] font-bold uppercase tracking-[0.18em] text-accent">
          Hidden from visitors
        </p>
        <h2 class="mt-2 font-display text-[20px] font-bold tracking-[-0.02em] text-ink">
          Coming soon: the team
        </h2>
        <p class="mt-2 text-[13.5px] leading-relaxed text-ink-soft">
          This section is in the page and in the builder, and in no visitor's browser. Show it from
          its Hidden chip in the layers tree, the right-click menu or the Inspector.
        </p>
        <div class="mt-4 flex flex-wrap gap-2">
          <.component component_name="chelekom-badge" site="Global" color="success">
            Editor
          </.component>
          <.component component_name="chelekom-badge" site="Global" color="warning">
            Runtime
          </.component>
        </div>
        <div class="mt-5 grid gap-4 sm:grid-cols-2">
          <div class="rounded-[12px] border border-line p-4">
            <h3 class="font-display text-[15px] font-bold text-ink">The editor team</h3>
            <p class="mt-1 text-[13px] text-ink-soft">Builds the canvas, the layers and the Inspector.</p>
          </div>
          <div class="rounded-[12px] border border-line p-4">
            <h3 class="font-display text-[15px] font-bold text-ink">The runtime team</h3>
            <p class="mt-1 text-[13px] text-ink-soft">Compiles every page a visitor opens.</p>
          </div>
        </div>
        <.component component_name="chelekom-stat-group" site="Global" id="about-team-stats" class="mt-5">
          <.component
            component_name="chelekom-stat"
            site="Global"
            id="about-team-people"
            title="People"
            value="2"
            description="Both hidden with the section around them"
          />
        </.component>
      </div>
      <p class="mt-8">
        <.link navigate={site_path("/:lang", @page.language)} class="text-[13px] font-bold text-accent">
          ← Back home
        </.link>
      </p>
    </article>
    """
  end

  # THE PAGE THAT USED TO BE THE HOME. `/:lang` is the home a first install writes now, the same on
  # every dev site, and the one page that shows what a runtime page can do and links to the rest
  # lives here, one click away in the header. Hooked, so the console says so the moment it mounts.
  defp showcase do
    %{
      name: "Showcase",
      title: "Showcase",
      path: "/:lang/showcase",
      section: "main",
      description: "Everything a runtime page can do, and a way into each demo page.",
      format: :heex,
      template: ~S"""
      <section
        id="localhost-showcase"
        phx-hook="LocalhostConsoleLogger"
        class="rounded-card border border-line bg-white px-8 py-14 text-center"
      >
        <p class="text-[12px] font-bold uppercase tracking-[0.18em] text-accent">Dev seed</p>
        <h1 class="mt-3 font-display text-[38px] font-bold leading-[1.15] tracking-[-0.03em] text-ink">
          Everything a runtime page can do
        </h1>
        <p class="mx-auto mt-4 max-w-[620px] text-[15px] leading-relaxed text-ink-soft">
          Every address on this site is a row in the database compiled to a Phoenix module — no route
          answers any of them. This page is hooked, so the console says so the moment it mounts.
        </p>
        <div class="mt-7 flex flex-wrap items-center justify-center gap-3">
          <.link
            navigate={site_path("/:lang/gallery", @page.language)}
            class="rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
          >
            Open the gallery
          </.link>
          <.link
            navigate={site_path("/:lang/pricing", @page.language)}
            class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
          >
            Pricing
          </.link>
        </div>
      </section>

      <.component component_name="chelekom-stat-group" site="Global" id="showcase-stats" class="mt-6">
        <.component
          component_name="chelekom-stat"
          site="Global"
          id="showcase-stat-sites"
          title="Seeded sites"
          value="3"
          description="localhost, site-a and site-b, each its own tenant"
        />
        <.component
          component_name="chelekom-stat"
          site="Global"
          id="showcase-stat-languages"
          title="Languages here"
          value="2"
          description="English and Arabic, both on /:lang"
        />
        <.component
          component_name="chelekom-stat"
          site="Global"
          id="showcase-stat-hooks"
          title="JS hooks"
          value="3"
          description="Two this site owns, one the whole node shares"
        />
      </.component>

      <section class="mt-6 grid gap-5 md:grid-cols-3">
        <.link
          :for={
            {title, body, path} <- [
              {"The kit, composed", "Tabs, tables, modals, drawers, steppers and a pager.", "/gallery"},
              {"Events and infos", "Page events, a timer, pb:say and the flash region.", "/messages"},
              {"Forms and uploads", "Two forms on one page, and a live file field.", "/forms"}
            ]
          }
          navigate={site_path("/:lang#{path}", @page.language)}
          class="rounded-card border border-line bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)] hover:border-accent"
        >
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">{title}</h2>
          <p class="mt-2 text-[13.5px] leading-relaxed text-ink-soft">{body}</p>
        </.link>
      </section>

      <section class="mt-6 flex flex-wrap items-center justify-between gap-4 rounded-card border border-line bg-white p-6">
        <div>
          <h2 class="font-display text-[20px] font-bold tracking-[-0.02em] text-ink">
            The captures, too
          </h2>
          <p class="mt-1 text-[13.5px] text-ink-soft">
            One page answers every feature, and one answers a path of any depth.
          </p>
        </div>
        <div class="flex flex-wrap gap-3">
          <.link
            navigate={site_path("/:lang/features/multi-tenant", @page.language)}
            class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
          >
            A :param page
          </.link>
          <.link
            navigate={site_path("/:lang/handbook/getting-started/install", @page.language)}
            class="rounded-[9px] bg-accent px-4 py-2 text-[12px] font-bold text-white"
          >
            A *rest page
          </.link>
        </div>
      </section>
      """,
      translations: %{"ar" => showcase_ar()}
    }
  end

  defp showcase_ar do
    %{
      title: "واجهة العرض",
      description: "كل ما تستطيع صفحة وقت التشغيل فعله، وطريق إلى كل صفحة تجريبية.",
      template: ~S"""
      <section
        id="localhost-showcase"
        phx-hook="LocalhostConsoleLogger"
        class="rounded-card border border-line bg-white px-8 py-14 text-center"
      >
        <p class="text-[12px] font-bold uppercase tracking-[0.18em] text-accent">بيانات تجريبية</p>
        <h1 class="mt-3 font-display text-[38px] font-bold leading-[1.15] tracking-[-0.03em] text-ink">
          كل ما تستطيع صفحة وقت التشغيل فعله
        </h1>
        <p class="mx-auto mt-4 max-w-[620px] text-[15px] leading-relaxed text-ink-soft">
          كل عنوان في هذا الموقع هو صف في قاعدة البيانات يُترجم إلى وحدة Phoenix — ولا
          يوجد مسار يجيب عن أي منها. لهذه الصفحة خطّاف، لذا تعلن وحدة التحكم لحظة تحميلها
          بنفسها.
        </p>
        <div class="mt-7 flex flex-wrap items-center justify-center gap-3">
          <.link
            navigate={site_path("/:lang/gallery", @page.language)}
            class="rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
          >
            افتح المعرض
          </.link>
          <.link
            navigate={site_path("/:lang/pricing", @page.language)}
            class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
          >
            التسعير
          </.link>
        </div>
      </section>

      <.component component_name="chelekom-stat-group" site="Global" id="showcase-stats" class="mt-6">
        <.component
          component_name="chelekom-stat"
          site="Global"
          id="showcase-stat-sites"
          title="المواقع التجريبية"
          value="3"
          description="localhost وsite-a وsite-b، كل منها مستأجر مستقل"
        />
        <.component
          component_name="chelekom-stat"
          site="Global"
          id="showcase-stat-languages"
          title="لغات هذا الموقع"
          value="2"
          description="الإنجليزية والعربية، كلتاهما على /:lang"
        />
        <.component
          component_name="chelekom-stat"
          site="Global"
          id="showcase-stat-hooks"
          title="خطّافات جافاسكريبت"
          value="3"
          description="خطّافان خاصان بهذا الموقع وخطّاف مشترك بين العقدة كلها"
        />
      </.component>

      <section class="mt-6 grid gap-5 md:grid-cols-3">
        <.link
          :for={
            {title, body, path} <- [
              {"المجموعة، مركّبة", "تبويبات وجدول ونافذة منبثقة ودرج ومراحل وترقيم الصفحات.", "/gallery"},
              {"الأحداث والإشعارات", "أحداث الصفحة ومؤقّت وpb:say ومنطقة الرسائل.", "/messages"},
              {"النماذج والرفع", "نموذجان في صفحة واحدة وحقل ملف مباشر.", "/forms"}
            ]
          }
          navigate={site_path("/:lang#{path}", @page.language)}
          class="rounded-card border border-line bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)] hover:border-accent"
        >
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">{title}</h2>
          <p class="mt-2 text-[13.5px] leading-relaxed text-ink-soft">{body}</p>
        </.link>
      </section>

      <section class="mt-6 flex flex-wrap items-center justify-between gap-4 rounded-card border border-line bg-white p-6">
        <div>
          <h2 class="font-display text-[20px] font-bold tracking-[-0.02em] text-ink">
            أقسام متغيرة أيضًا
          </h2>
          <p class="mt-1 text-[13.5px] text-ink-soft">
            صفحة واحدة تجيب عن كل الميزات، وصفحة تجيب عن مسار بأي عمق.
          </p>
        </div>
        <div class="flex flex-wrap gap-3">
          <.link
            navigate={site_path("/:lang/features/multi-tenant", @page.language)}
            class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
          >
            صفحة :param
          </.link>
          <.link
            navigate={site_path("/:lang/handbook/getting-started/install", @page.language)}
            class="rounded-[9px] bg-accent px-4 py-2 text-[12px] font-bold text-white"
          >
            صفحة *rest
          </.link>
        </div>
      </section>
      """
    }
  end

  defp pricing do
    %{
      name: "Pricing",
      title: "Pricing",
      path: "/:lang/pricing",
      section: "main",
      description:
        "Tabs, a comparison table and an accordion — three kit components on one page.",
      format: :heex,
      template: ~S"""
      <section class="rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">Pricing</h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          Everything on this page is a component stored in the database. Open it in the builder and
          the tabs, the table and the accordion are all still components.
        </p>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <.component
          component_name="chelekom-tabs"
          site="Global"
          id="pricing-tabs"
          variant="pills"
          color="primary"
          size="medium"
        >
          <:tab>Monthly</:tab>
          <:tab>Yearly</:tab>
          <:panel>
            <div class="grid gap-5 md:grid-cols-3">
              <article
                :for={
                  {plan, price, line} <- [
                    {"Starter", "€0", "One site, one editor, every feature."},
                    {"Team", "€29", "Five sites and a draft review step."},
                    {"Agency", "€99", "Unlimited sites and your own kits."}
                  ]
                }
                class="rounded-card border border-line p-5"
              >
                <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
                  {plan}
                </h2>
                <p class="mt-1 font-display text-[28px] font-bold text-accent">{price}</p>
                <p class="mt-2 text-[13px] text-ink-soft">{line}</p>
              </article>
            </div>
          </:panel>
          <:panel>
            <p class="text-[13.5px] text-ink-soft">
              Two months free on every plan. The numbers are the same otherwise.
            </p>
          </:panel>
        </.component>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <h2 class="mb-4 font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
          What is in each plan
        </h2>
        <.component component_name="chelekom-table" site="Global" id="pricing-table" color="natural">
          <:header>Feature</:header>
          <:header>Starter</:header>
          <:header>Team</:header>
          <:header>Agency</:header>
          <.component component_name="chelekom-tr" site="Global" :for={
            {feature, starter, team, agency} <- [
              {"Sites", "1", "5", "Unlimited"},
              {"Page builder", "Yes", "Yes", "Yes"},
              {"Draft review", "No", "Yes", "Yes"},
              {"Own UI kits", "No", "No", "Yes"}
            ]
          }>
            <.component component_name="chelekom-td" site="Global">{feature}</.component>
            <.component component_name="chelekom-td" site="Global">{starter}</.component>
            <.component component_name="chelekom-td" site="Global">{team}</.component>
            <.component component_name="chelekom-td" site="Global">{agency}</.component>
          </.component>
        </.component>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <h2 class="mb-4 font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
          Questions
        </h2>
        <.component
          component_name="chelekom-accordion"
          site="Global"
          id="pricing-faq"
          variant="bordered"
          color="natural"
        >
          <:item id="faq-billing" title="Can I change plan later?">
            Yes. The change takes effect on the next invoice and nothing is lost.
          </:item>
          <:item id="faq-data" title="Where does my content live?">
            In your own database. Every page, layout and component is a row you can export.
          </:item>
          <:item id="faq-cancel" title="What happens if I stop paying?">
            The sites stay published on the free plan's limits until you decide.
          </:item>
        </.component>
      </section>

      <p class="mt-6 text-[13px]">
        <.link navigate={site_path("/:lang/gallery", @page.language)} class="font-bold text-accent">
          See the rest of the kit →
        </.link>
      </p>
      """,
      translations: %{"ar" => pricing_ar()}
    }
  end

  defp pricing_ar do
    %{
      title: "التسعير",
      description: "تبويبات وجدول مقارنة وأكورديون — ثلاثة مكوّنات من المجموعة في صفحة واحدة.",
      template: ~S"""
      <section class="rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">التسعير</h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          كل ما تراه في هذه الصفحة مكوّن محفوظ في قاعدة البيانات. افتحه في منشئ الصفحات
          وعدّله؛ ستبقى التبويبات والجدول والأكورديون هي المكوّنات نفسها.
        </p>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <.component
          component_name="chelekom-tabs"
          site="Global"
          id="pricing-tabs"
          variant="pills"
          color="primary"
          size="medium"
        >
          <:tab>شهري</:tab>
          <:tab>سنوي</:tab>
          <:panel>
            <div class="grid gap-5 md:grid-cols-3">
              <article
                :for={
                  {plan, price, line} <- [
                    {"المبتدئ", "€٠", "موقع واحد، محرر واحد، كل الإمكانات."},
                    {"الفريق", "€٢٩", "خمسة مواقع ومرحلة مراجعة للمسودات."},
                    {"الوكالة", "€٩٩", "مواقع غير محدودة ومجموعاتك الخاصة."}
                  ]
                }
                class="rounded-card border border-line p-5"
              >
                <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
                  {plan}
                </h2>
                <p class="mt-1 font-display text-[28px] font-bold text-accent">{price}</p>
                <p class="mt-2 text-[13px] text-ink-soft">{line}</p>
              </article>
            </div>
          </:panel>
          <:panel>
            <p class="text-[13.5px] text-ink-soft">
              في كل الخطط تحصل على شهرين مجانًا. عدا ذلك، الأرقام هي نفسها التي رأيتها.
            </p>
          </:panel>
        </.component>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <h2 class="mb-4 font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
          ما تتضمنه كل خطة
        </h2>
        <.component component_name="chelekom-table" site="Global" id="pricing-table" color="natural">
          <:header>الميزة</:header>
          <:header>المبتدئ</:header>
          <:header>الفريق</:header>
          <:header>الوكالة</:header>
          <.component component_name="chelekom-tr" site="Global" :for={
            {feature, starter, team, agency} <- [
              {"المواقع", "١", "٥", "غير محدود"},
              {"منشئ الصفحات", "نعم", "نعم", "نعم"},
              {"مراجعة المسودات", "لا", "نعم", "نعم"},
              {"مجموعة خاصة", "لا", "لا", "نعم"}
            ]
          }>
            <.component component_name="chelekom-td" site="Global">{feature}</.component>
            <.component component_name="chelekom-td" site="Global">{starter}</.component>
            <.component component_name="chelekom-td" site="Global">{team}</.component>
            <.component component_name="chelekom-td" site="Global">{agency}</.component>
          </.component>
        </.component>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <h2 class="mb-4 font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
          الأسئلة
        </h2>
        <.component
          component_name="chelekom-accordion"
          site="Global"
          id="pricing-faq"
          variant="bordered"
          color="natural"
        >
          <:item id="faq-billing" title="هل يمكنني تغيير خطتي لاحقًا؟">
            نعم. يسري التغيير من الفاتورة التالية ولا يضيع شيء.
          </:item>
          <:item id="faq-data" title="أين يُحفظ محتواي؟">
            في قاعدة بياناتك أنت. كل صفحة وتخطيط ومكوّن هو صف يمكنك تصديره.
          </:item>
          <:item id="faq-cancel" title="ماذا يحدث إذا أوقفت الدفع؟">
            تبقى المواقع منشورة بحدود الخطة المجانية إلى أن تقرر غير ذلك.
          </:item>
        </.component>
      </section>

      <p class="mt-6 text-[13px]">
        <.link navigate={site_path("/:lang/gallery", @page.language)} class="font-bold text-accent">
          شاهد بقية المجموعة ←
        </.link>
      </p>
      """
    }
  end

  # THE HOOK NAMES ARE THIS SITE'S OWN. A site hook is registered under its site's prefix, so
  # `LocalhostConsoleLogger` works here and nowhere else — which is exactly why this list belongs to
  # one site. A global hook (`GlobalChelekomClipboard`) is registered for everyone and carries no
  # prefix.
  defp gallery do
    %{
      name: "Gallery",
      title: "Gallery",
      path: "/:lang/gallery",
      section: "main",
      description:
        "Every interactive part of the kit, and the way into the rest of the dev pages.",
      format: :heex,
      template: ~S"""
      <.component component_name="chelekom-breadcrumb" site="Global" id="gallery-crumbs">
        <:item link={site_path("/:lang", @page.language)} title="Home">Home</:item>
        <:item title="Gallery">Gallery</:item>
      </.component>

      <section class="mt-5 rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">
          The kit, working
        </h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          Click everything. A modal, a drawer, a tooltip, a toast, a stepper and a pager, each one a
          component compiled out of the database.
        </p>
      </section>

      <section class="mt-6 grid gap-5 md:grid-cols-2">
        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">Overlays</h2>
          <div class="mt-4 flex flex-wrap items-center gap-3">
            <button
              type="button"
              id="gallery-open-modal"
              phx-click={JS.exec("data-pb-open", to: "#gallery-modal")}
              class="rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
            >
              Open the modal
            </button>
            <button
              type="button"
              id="gallery-open-drawer"
              phx-click={JS.exec("data-pb-open", to: "#gallery-drawer")}
              class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
            >
              Open the drawer
            </button>
            <.component component_name="chelekom-tooltip" site="Global" id="gallery-tip" color="dark">
              <:trigger>
                <span class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink">
                  Hover me
                </span>
              </:trigger>
              <:content>A tooltip, positioned by the kit.</:content>
            </.component>
          </div>

          <.component
            component_name="chelekom-modal"
            site="Global"
            id="gallery-modal"
            title="A modal from the database"
            color="natural"
          >
            <p class="text-[13.5px] text-ink-soft">
              Nothing here was written in Elixir. The component, its styling and this text are rows.
            </p>
          </.component>

          <.component
            component_name="chelekom-drawer"
            site="Global"
            id="gallery-drawer"
            title="A drawer"
            position="right"
          >
            <p class="text-[13.5px] text-ink-soft">
              Drawers, modals and toasts all share the kit's show and hide commands.
            </p>
          </.component>
        </div>

        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">Progress</h2>
          <.component
            component_name="chelekom-stepper"
            site="Global"
            id="gallery-stepper"
            color="primary"
            class="mt-4"
          >
            <.component component_name="chelekom-stepper-section" site="Global" id="step-1">
              Write
            </.component>
            <.component component_name="chelekom-stepper-section" site="Global" id="step-2">
              Review
            </.component>
            <.component component_name="chelekom-stepper-section" site="Global" id="step-3">
              Publish
            </.component>
          </.component>
          <.component
            component_name="chelekom-progress"
            site="Global"
            id="gallery-progress"
            value={64}
            color="primary"
            class="mt-6"
          />
          <div class="mt-6 flex flex-wrap items-center gap-2">
            <.component component_name="chelekom-badge" site="Global" color="success">Live</.component>
            <.component component_name="chelekom-badge" site="Global" color="warning">Draft</.component>
            <.component component_name="chelekom-badge" site="Global" color="danger">Archived</.component>
          </div>
        </div>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">Paging</h2>
        <.component
          component_name="chelekom-pagination"
          site="Global"
          id="gallery-pager"
          total={40}
          active={1}
          color="primary"
          class="mt-4"
        />
      </section>

      <%!-- A TENANT HOOK AND A GLOBAL ONE, side by side. The difference is invisible in the markup
            and total in the browser: an unregistered hook name is an attribute and nothing else. --%>
      <section class="mt-6 grid gap-5 md:grid-cols-2">
        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
            This site's own JS hook
          </h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            Open the console and click. The hook row belongs to localhost alone.
          </p>
          <button
            type="button"
            id="gallery-console-logger"
            phx-hook="LocalhostConsoleLogger"
            class="mt-4 rounded-[9px] bg-accent px-4 py-2 text-[12px] font-bold text-white"
          >
            Log to console
          </button>
        </div>
        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
            A global JS hook
          </h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            The kit's clipboard hook is installed once for every site on the node.
          </p>
          <.component
            component_name="chelekom-clipboard"
            site="Global"
            id="gallery-copy"
            text="mix run priv/repo/dev_seeds.exs"
            class="mt-4 inline-block"
          >
            <:trigger>
              <span class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink">
                Copy the seed command
              </span>
            </:trigger>
          </.component>
        </div>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
          The rest of the dev pages
        </h2>
        <ul class="mt-4 grid gap-2 text-[13.5px] sm:grid-cols-2">
          <li :for={
            {label, path} <- [
              {"Pricing — tabs, table, accordion", "/pricing"},
              {"Messages — events, infos and flashes", "/messages"},
              {"Forms — two independent forms", "/forms"},
              {"Upload — a live file field", "/upload"},
              {"A :param page", "/features/multi-tenant"},
              {"A *rest page", "/handbook/getting-started/install"},
              {"Terms", "/terms"}
            ]
          }>
            <.link
              navigate={site_path("/:lang#{path}", @page.language)}
              class="font-medium text-accent hover:underline"
            >
              {label}
            </.link>
          </li>
        </ul>
      </section>
      """,
      translations: %{"ar" => gallery_ar()}
    }
  end

  defp gallery_ar do
    %{
      title: "المعرض",
      description: "كل جزء تفاعلي من المجموعة في مكان واحد، وطريق إلى بقية صفحات التطوير.",
      template: ~S"""
      <.component component_name="chelekom-breadcrumb" site="Global" id="gallery-crumbs">
        <:item link={site_path("/:lang", @page.language)} title="الرئيسية">الرئيسية</:item>
        <:item title="المعرض">المعرض</:item>
      </.component>

      <section class="mt-5 rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">
          المجموعة قيد العمل
        </h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          انقر على كل شيء. نافذة منبثقة، درج، تلميح عائم، إشعار، مراحل، و
          ترقيم صفحات — كلٌّ منها مكوّن مأخوذ من قاعدة البيانات.
        </p>
      </section>

      <section class="mt-6 grid gap-5 md:grid-cols-2">
        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
            طبقات فوق الصفحة
          </h2>
          <div class="mt-4 flex flex-wrap items-center gap-3">
            <button
              type="button"
              id="gallery-open-modal"
              phx-click={JS.exec("data-pb-open", to: "#gallery-modal")}
              class="rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
            >
              فتح النافذة المنبثقة
            </button>
            <button
              type="button"
              id="gallery-open-drawer"
              phx-click={JS.exec("data-pb-open", to: "#gallery-drawer")}
              class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
            >
              فتح الدرج
            </button>
            <.component component_name="chelekom-tooltip" site="Global" id="gallery-tip" color="dark">
              <:trigger>
                <span class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink">
                  مرّر المؤشر فوقي
                </span>
              </:trigger>
              <:content>تلميح عائم تضعه المجموعة بنفسها.</:content>
            </.component>
          </div>

          <.component
            component_name="chelekom-modal"
            site="Global"
            id="gallery-modal"
            title="نافذة منبثقة من قاعدة البيانات"
            color="natural"
          >
            <p class="text-[13.5px] text-ink-soft">
              لم يُكتب شيء هنا بلغة إليكسير. المكوّن وأسلوبه وهذا النص نفسه كلها صفوف في
              قاعدة البيانات.
            </p>
          </.component>

          <.component
            component_name="chelekom-drawer"
            site="Global"
            id="gallery-drawer"
            title="درج"
            position="right"
          >
            <p class="text-[13.5px] text-ink-soft">
              الأدراج والنوافذ المنبثقة والإشعارات كلها تستخدم أوامر الإظهار والإخفاء نفسها
              في المجموعة.
            </p>
          </.component>
        </div>

        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">التقدم</h2>
          <.component
            component_name="chelekom-stepper"
            site="Global"
            id="gallery-stepper"
            color="primary"
            class="mt-4"
          >
            <.component component_name="chelekom-stepper-section" site="Global" id="step-1">
              الكتابة
            </.component>
            <.component component_name="chelekom-stepper-section" site="Global" id="step-2">
              المراجعة
            </.component>
            <.component component_name="chelekom-stepper-section" site="Global" id="step-3">
              النشر
            </.component>
          </.component>
          <.component
            component_name="chelekom-progress"
            site="Global"
            id="gallery-progress"
            value={64}
            color="primary"
            class="mt-6"
          />
          <div class="mt-6 flex flex-wrap items-center gap-2">
            <.component component_name="chelekom-badge" site="Global" color="success">نشط</.component>
            <.component component_name="chelekom-badge" site="Global" color="warning">
              مسودة
            </.component>
            <.component component_name="chelekom-badge" site="Global" color="danger">
              مؤرشف
            </.component>
          </div>
        </div>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">ترقيم الصفحات</h2>
        <.component
          component_name="chelekom-pagination"
          site="Global"
          id="gallery-pager"
          total={40}
          active={1}
          color="primary"
          class="mt-4"
        />
      </section>

      <section class="mt-6 grid gap-5 md:grid-cols-2">
        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
            خطّاف جافاسكريبت خاص بهذا الموقع
          </h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            افتح وحدة التحكم وانقر. هذا الخطّاف يخص localhost فقط.
          </p>
          <button
            type="button"
            id="gallery-console-logger"
            phx-hook="LocalhostConsoleLogger"
            class="mt-4 rounded-[9px] bg-accent px-4 py-2 text-[12px] font-bold text-white"
          >
            تسجيل في وحدة التحكم
          </button>
        </div>
        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
            خطّاف جافاسكريبت عام
          </h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            يُثبَّت خطّاف الحافظة في المجموعة مرة واحدة لكل مواقع هذه العقدة.
          </p>
          <.component
            component_name="chelekom-clipboard"
            site="Global"
            id="gallery-copy"
            text="mix run priv/repo/dev_seeds.exs"
            class="mt-4 inline-block"
          >
            <:trigger>
              <span class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink">
                نسخ أمر seed
              </span>
            </:trigger>
          </.component>
        </div>
      </section>

      <section class="mt-6 rounded-card border border-line bg-white p-6">
        <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
          بقية صفحات التطوير
        </h2>
        <ul class="mt-4 grid gap-2 text-[13.5px] sm:grid-cols-2">
          <li :for={
            {label, path} <- [
              {"التسعير — تبويبات وجدول وأكورديون", "/pricing"},
              {"الرسائل — أحداث وإشعارات ورسائل فورية", "/messages"},
              {"النماذج — نموذجان مستقلان", "/forms"},
              {"الرفع — حقل رفع مباشر", "/upload"},
              {"صفحة :param", "/features/multi-tenant"},
              {"صفحة *rest", "/handbook/getting-started/install"},
              {"شروط الاستخدام", "/terms"}
            ]
          }>
            <.link
              navigate={site_path("/:lang#{path}", @page.language)}
              class="font-medium text-accent hover:underline"
            >
              {label}
            </.link>
          </li>
        </ul>
      </section>
      """
    }
  end

  # EVERY WAY A PAGE CAN SAY SOMETHING, on one page: a click that flashes without reaching a
  # handler (`pb:say`), a click that does reach one (`demo_count`), and a message the page sends
  # itself and answers in an info handler (`:demo_tick`). The layout renders the flash region, so
  # the compiled page adds none of its own.
  defp messages do
    %{
      name: "Messages",
      title: "Messages",
      path: "/:lang/messages",
      section: "main",
      description: "Page events, page infos, pb:say and a toast the page opens and closes.",
      format: :heex,
      events: [
        %{
          name: "demo_count",
          code: ~S"""
          count = (socket.assigns[:demo_count] || 0) + 1
          Process.send_after(self(), :demo_tick, 1_500)
          {:noreply, assign(socket, :demo_count, count)}
          """
        }
      ],
      infos: [
        %{
          name: ":demo_tick",
          code: ~S"""
          {:noreply, put_flash(socket, :info, "Counted #{socket.assigns[:demo_count] || 0} so far.")}
          """
        }
      ],
      template: ~S"""
      <section class="rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">Messages</h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          Three ways a page talks to whoever is reading it. The banner they appear in is the
          layout's, which is why no page needs one of its own.
        </p>
      </section>

      <section class="mt-6 grid gap-5 md:grid-cols-3">
        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">A flash</h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            No handler anywhere — the click carries the words with it.
          </p>
          <button
            type="button"
            id="say-something-good"
            phx-click={
              JS.push("pb:say", value: %{"kind" => "info", "message" => "Said from the page itself."})
            }
            class="mt-4 rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
          >
            Say something good
          </button>
        </div>

        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">An event</h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            The page's own `demo_count` handler counts, then asks itself to speak in a second and
            a half.
          </p>
          <button
            type="button"
            id="count-me"
            phx-click="demo_count"
            class="mt-4 rounded-[9px] bg-accent px-4 py-2 text-[12px] font-bold text-white"
          >
            Count me ({assigns[:demo_count] || 0})
          </button>
        </div>

        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">A toast</h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            Shown and hidden in the browser, with no round trip at all.
          </p>
          <div class="mt-4 flex flex-wrap gap-2">
            <button
              type="button"
              id="open-the-toast"
              phx-click={JS.show(to: "#demo-toast")}
              class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
            >
              Open the toast
            </button>
            <button
              type="button"
              id="close-the-toast"
              phx-click={JS.hide(to: "#demo-toast")}
              class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
            >
              Close it
            </button>
          </div>
        </div>
      </section>

      <.component
        component_name="chelekom-toast"
        site="Global"
        id="demo-toast"
        color="success"
        class="hidden"
      >
        This toast is a kit component the page shows and hides itself.
      </.component>
      """,
      translations: %{"ar" => messages_ar()}
    }
  end

  defp messages_ar do
    %{
      title: "الرسائل",
      description: "أحداث الصفحة وإشعارات الصفحة وpb:say وإشعار تفتحه الصفحة نفسها وتغلقه.",
      template: ~S"""
      <section class="rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">الرسائل</h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          ثلاث طرق تتحدث بها الصفحة مع قارئها. الشريط الذي تظهر فيه هذه الرسائل
          يتبع التخطيط، ولذلك لا تحتاج أي صفحة إلى شريط خاص بها.
        </p>
      </section>

      <section class="mt-6 grid gap-5 md:grid-cols-3">
        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
            رسالة فورية
          </h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            لا يوجد هنا أي معالج — النقرة نفسها تحمل الرسالة معها.
          </p>
          <button
            type="button"
            id="say-something-good"
            phx-click={
              JS.push("pb:say", value: %{"kind" => "info", "message" => "قالت الصفحة هذه الرسالة بنفسها."})
            }
            class="mt-4 rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
          >
            قل كلمة طيبة
          </button>
        </div>

        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">حدث</h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            يعدّ المعالج الخاص `demo_count` في هذه الصفحة، ثم يطلب من نفسه أن يتكلم بعد ثانية
            ونصف.
          </p>
          <button
            type="button"
            id="count-me"
            phx-click="demo_count"
            class="mt-4 rounded-[9px] bg-accent px-4 py-2 text-[12px] font-bold text-white"
          >
            عُدّني ({assigns[:demo_count] || 0})
          </button>
        </div>

        <div class="rounded-card border border-line bg-white p-6">
          <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">
            إشعار
          </h2>
          <p class="mt-2 text-[13px] text-ink-soft">
            يظهر ويختفي بالكامل في المتصفح، دون أي ذهاب وإياب إلى الخادم.
          </p>
          <div class="mt-4 flex flex-wrap gap-2">
            <button
              type="button"
              id="open-the-toast"
              phx-click={JS.show(to: "#demo-toast")}
              class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
            >
              فتح الإشعار
            </button>
            <button
              type="button"
              id="close-the-toast"
              phx-click={JS.hide(to: "#demo-toast")}
              class="rounded-[9px] border border-line px-4 py-2 text-[12px] font-bold text-ink"
            >
              إغلاقه
            </button>
          </div>
        </div>
      </section>

      <.component
        component_name="chelekom-toast"
        site="Global"
        id="demo-toast"
        color="success"
        class="hidden"
      >
        هذا الإشعار مكوّن من المجموعة، والصفحة نفسها هي التي تُظهره وتُخفيه.
      </.component>
      """
    }
  end

  # A PAGE TO DEVELOP THE FORM MACHINERY AGAINST, and two of them deliberately: one form is not
  # enough to catch the bug that matters, which is one form's typing marking the other's fields.
  defp forms do
    %{
      name: "Forms",
      title: "Forms",
      path: "/:lang/forms",
      section: "main",
      description: "Two independent forms, for exercising the form machinery in development.",
      format: :heex,
      template: ~S"""
      <section class="rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">Forms</h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          Two forms on one page, each with its own name, its own events and its own errors. Typing
          in one must never mark the other.
        </p>
      </section>

      <.form
        :let={f}
        id="signup-form"
        as={:signup}
        for={assigns[:signup_form]}
        phx-change="signup_validate"
        phx-submit="signup_submit"
        data-success="Signed up."
        class="mt-6 space-y-5 rounded-card border border-line bg-white p-7"
      >
        <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">Sign up</h2>
        <.component
          component_name="chelekom-text-field"
          site="Global"
          id="signup-full-name"
          field={f[:full_name]}
          label="Full name"
          required
          minlength="2"
          maxlength="80"
        />
        <.component
          component_name="chelekom-email-field"
          site="Global"
          id="signup-email"
          field={f[:email]}
          label="Email"
          required
          data-format="email"
        />
        <.component
          component_name="chelekom-number-field"
          site="Global"
          id="signup-age"
          field={f[:age]}
          label="Age"
          min="13"
          max="120"
        />
        <.component
          component_name="chelekom-url-field"
          site="Global"
          id="signup-site"
          field={f[:site]}
          label="Website"
          data-format="url"
        />
        <.component
          component_name="chelekom-native-select"
          site="Global"
          id="signup-plan"
          field={f[:plan]}
          label="Plan"
          required
        >
          <:option :for={plan <- ["Free", "Team", "Agency"]} value={plan}>{plan}</:option>
        </.component>
        <.component
          component_name="chelekom-checkbox-field"
          site="Global"
          id="signup-terms"
          field={f[:terms]}
          label="I accept the terms"
          required
        />
        <button
          type="submit"
          class="rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
        >
          Create account
        </button>
      </.form>

      <.form
        :let={f}
        id="feedback-form"
        as={:feedback}
        for={assigns[:feedback_form]}
        phx-change="feedback_validate"
        phx-submit="feedback_submit"
        data-success="Thanks for the feedback."
        class="mt-6 space-y-5 rounded-card border border-line bg-white p-7"
      >
        <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">Feedback</h2>
        <fieldset class="space-y-4 rounded-[12px] border border-line p-5">
          <legend class="px-1 text-[12.5px] font-bold text-ink">About you</legend>
          <.component
            component_name="chelekom-text-field"
            site="Global"
            id="feedback-name"
            field={f[:name]}
            label="Name"
            minlength="2"
          />
          <.component
            component_name="chelekom-email-field"
            site="Global"
            id="feedback-reply-to"
            field={f[:reply_to]}
            label="Reply to"
            data-format="email"
          />
        </fieldset>
        <.component
          component_name="chelekom-text-field"
          site="Global"
          id="feedback-subject"
          field={f[:subject]}
          label="Subject"
          required
          minlength="3"
        />
        <.component
          component_name="chelekom-textarea-field"
          site="Global"
          id="feedback-body"
          field={f[:body]}
          label="Message"
          required
          minlength="10"
          maxlength="2000"
        />
        <button
          type="submit"
          class="rounded-[9px] bg-accent px-4 py-2 text-[12px] font-bold text-white"
        >
          Send feedback
        </button>
      </.form>
      """,
      translations: %{"ar" => forms_ar()}
    }
  end

  defp forms_ar do
    %{
      title: "النماذج",
      description: "نموذجان مستقلان لتجربة آلية النماذج في بيئة التطوير.",
      template: ~S"""
      <section class="rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">النماذج</h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          نموذجان في صفحة واحدة، لكل منهما اسمه وأحداثه وأخطاؤه الخاصة. الكتابة في أحدهما يجب ألا
          تُعلّم الآخر أبدًا.
        </p>
      </section>

      <.form
        :let={f}
        id="signup-form"
        as={:signup}
        for={assigns[:signup_form]}
        phx-change="signup_validate"
        phx-submit="signup_submit"
        data-success="تم التسجيل."
        class="mt-6 space-y-5 rounded-card border border-line bg-white p-7"
      >
        <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">التسجيل</h2>
        <.component
          component_name="chelekom-text-field"
          site="Global"
          id="signup-full-name"
          field={f[:full_name]}
          label="الاسم الكامل"
          required
          minlength="2"
          maxlength="80"
        />
        <.component
          component_name="chelekom-email-field"
          site="Global"
          id="signup-email"
          field={f[:email]}
          label="البريد الإلكتروني"
          required
          data-format="email"
        />
        <.component
          component_name="chelekom-number-field"
          site="Global"
          id="signup-age"
          field={f[:age]}
          label="العمر"
          min="13"
          max="120"
        />
        <.component
          component_name="chelekom-url-field"
          site="Global"
          id="signup-site"
          field={f[:site]}
          label="الموقع"
          data-format="url"
        />
        <.component
          component_name="chelekom-native-select"
          site="Global"
          id="signup-plan"
          field={f[:plan]}
          label="الخطة"
          required
        >
          <:option :for={plan <- ["مجانية", "الفريق", "الوكالة"]} value={plan}>{plan}</:option>
        </.component>
        <.component
          component_name="chelekom-checkbox-field"
          site="Global"
          id="signup-terms"
          field={f[:terms]}
          label="أوافق على الشروط"
          required
        />
        <button
          type="submit"
          class="rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
        >
          إنشاء حساب
        </button>
      </.form>

      <.form
        :let={f}
        id="feedback-form"
        as={:feedback}
        for={assigns[:feedback_form]}
        phx-change="feedback_validate"
        phx-submit="feedback_submit"
        data-success="شكرًا على ملاحظاتك."
        class="mt-6 space-y-5 rounded-card border border-line bg-white p-7"
      >
        <h2 class="font-display text-[17px] font-bold tracking-[-0.02em] text-ink">الملاحظات</h2>
        <fieldset class="space-y-4 rounded-[12px] border border-line p-5">
          <legend class="px-1 text-[12.5px] font-bold text-ink">عنك</legend>
          <.component
            component_name="chelekom-text-field"
            site="Global"
            id="feedback-name"
            field={f[:name]}
            label="الاسم"
            minlength="2"
          />
          <.component
            component_name="chelekom-email-field"
            site="Global"
            id="feedback-reply-to"
            field={f[:reply_to]}
            label="بريد الرد"
            data-format="email"
          />
        </fieldset>
        <.component
          component_name="chelekom-text-field"
          site="Global"
          id="feedback-subject"
          field={f[:subject]}
          label="الموضوع"
          required
          minlength="3"
        />
        <.component
          component_name="chelekom-textarea-field"
          site="Global"
          id="feedback-body"
          field={f[:body]}
          label="الرسالة"
          required
          minlength="10"
          maxlength="2000"
        />
        <button
          type="submit"
          class="rounded-[9px] bg-accent px-4 py-2 text-[12px] font-bold text-white"
        >
          إرسال الملاحظات
        </button>
      </.form>
      """
    }
  end

  defp upload do
    %{
      name: "Upload",
      title: "Upload",
      path: "/:lang/upload",
      section: "main",
      description: "A live file field, declared by the page and consumed by its form.",
      format: :heex,
      uploads: [%{"name" => "attachment", "accept" => "image/*,.pdf", "max_entries" => 2}],
      template: ~S"""
      <section class="rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">Upload</h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          The page declares the upload and the kit's file field is handed it. Submitting consumes
          the files and the descriptors travel with the rest of the values.
        </p>
      </section>

      <.form
        :let={f}
        id="attachment-form"
        as={:attachment}
        for={assigns[:attachment_form]}
        phx-change="attachment_validate"
        phx-submit="attachment_submit"
        data-success="Uploaded."
        class="mt-6 space-y-5 rounded-card border border-line bg-white p-7"
      >
        <.component
          component_name="chelekom-text-field"
          site="Global"
          id="attachment-note"
          field={f[:note]}
          label="What is this?"
          required
          minlength="3"
        />
        <.component
          component_name="chelekom-file-field"
          site="Global"
          id="attachment-field"
          live
          upload={@uploads.attachment}
          label="Pick a picture or a PDF"
        />
        <button
          type="submit"
          class="rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
        >
          Send it
        </button>
      </.form>
      """,
      translations: %{"ar" => upload_ar()}
    }
  end

  defp upload_ar do
    %{
      title: "الرفع",
      description: "حقل رفع مباشر، تعلنه الصفحة نفسها ويستهلكه نموذجها.",
      template: ~S"""
      <section class="rounded-card border border-line bg-white px-7 py-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">الرفع</h1>
        <p class="mt-2 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          تعلن الصفحة عن الرفع ويُسلَّم إليها حقل الملف في المجموعة. عند إرسال النموذج تُستهلك
          الملفات ويذهب واصفها مع بقية القيم.
        </p>
      </section>

      <.form
        :let={f}
        id="attachment-form"
        as={:attachment}
        for={assigns[:attachment_form]}
        phx-change="attachment_validate"
        phx-submit="attachment_submit"
        data-success="تم الرفع."
        class="mt-6 space-y-5 rounded-card border border-line bg-white p-7"
      >
        <.component
          component_name="chelekom-text-field"
          site="Global"
          id="attachment-note"
          field={f[:note]}
          label="ما هذا؟"
          required
          minlength="3"
        />
        <.component
          component_name="chelekom-file-field"
          site="Global"
          id="attachment-field"
          live
          upload={@uploads.attachment}
          label="اختر صورة أو ملف PDF"
        />
        <button
          type="submit"
          class="rounded-[9px] bg-[#17161a] px-4 py-2 text-[12px] font-bold text-white"
        >
          إرسال
        </button>
      </.form>
      """
    }
  end

  defp feature do
    %{
      name: "Feature",
      title: "Feature",
      path: "/:lang/features/:slug",
      section: "main",
      description: "One page for every feature — a :param capture read straight off the address.",
      format: :heex,
      template: ~S"""
      <article class="rounded-card border border-line bg-white px-7 py-8">
        <p class="text-[12px] font-bold uppercase tracking-[0.18em] text-accent">Feature</p>
        <h1 id="feature-slug" class="mt-3 font-display text-[30px] font-bold tracking-[-0.03em] text-ink">
          {@query_params["slug"]}
        </h1>
        <p class="mt-3 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          This one page answers every address under <code>/features/</code>. The captured segment
          arrives in <code>@query_params</code> under its own name, exactly as a query string would.
        </p>
        <div class="mt-6 flex flex-wrap gap-2 text-[13px]">
          <.link
            :for={slug <- ["multi-tenant", "page-builder", "runtime-css"]}
            navigate={site_path("/:lang/features/:slug", %{"lang" => @page.language, "slug" => slug})}
            class="rounded-[9px] border border-line px-3 py-1.5 font-medium text-ink hover:text-accent"
          >
            {slug}
          </.link>
        </div>
      </article>
      """,
      translations: %{"ar" => feature_ar()}
    }
  end

  defp feature_ar do
    %{
      title: "ميزة",
      description: "صفحة واحدة لكل الميزات — تلتقط المعامل :param مباشرة من العنوان.",
      template: ~S"""
      <article class="rounded-card border border-line bg-white px-7 py-8">
        <p class="text-[12px] font-bold uppercase tracking-[0.18em] text-accent">ميزة</p>
        <h1 id="feature-slug" class="mt-3 font-display text-[30px] font-bold tracking-[-0.03em] text-ink">
          {@query_params["slug"]}
        </h1>
        <p class="mt-3 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          هذه الصفحة الواحدة تجيب عن كل عنوان تحت <code>/features/</code>. الجزء الملتقط من العنوان،
          تمامًا مثل معامل الاستعلام، متاح تحت اسمه في <code>@query_params</code>.
        </p>
        <div class="mt-6 flex flex-wrap gap-2 text-[13px]">
          <.link
            :for={slug <- ["multi-tenant", "page-builder", "runtime-css"]}
            navigate={site_path("/:lang/features/:slug", %{"lang" => @page.language, "slug" => slug})}
            class="rounded-[9px] border border-line px-3 py-1.5 font-medium text-ink hover:text-accent"
          >
            {slug}
          </.link>
        </div>
      </article>
      """
    }
  end

  defp handbook do
    %{
      name: "Handbook",
      title: "Handbook",
      path: "/:lang/handbook/*rest",
      section: "main",
      description: "Everything under one address — a *rest capture, however deep it goes.",
      format: :heex,
      template: ~S"""
      <article class="rounded-card border border-line bg-white px-7 py-8">
        <p class="text-[12px] font-bold uppercase tracking-[0.18em] text-accent">Handbook</p>
        <h1 id="handbook-rest" class="mt-3 font-display text-[26px] font-bold tracking-[-0.03em] text-ink">
          {@query_params["rest"]}
        </h1>
        <p class="mt-3 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          A rest capture takes the whole tail of the address, so one row answers a tree of them.
        </p>
        <ul class="mt-6 space-y-2 text-[13px]">
          <li :for={rest <- ["getting-started/install", "getting-started/first-page", "recipes/seo"]}>
            <.link
              navigate={site_path("/:lang/handbook/*rest", %{"lang" => @page.language, "rest" => rest})}
              class="font-medium text-accent hover:underline"
            >
              /handbook/{rest}
            </.link>
          </li>
        </ul>
      </article>
      """,
      translations: %{"ar" => handbook_ar()}
    }
  end

  defp handbook_ar do
    %{
      title: "الدليل",
      description: "كل شيء تحت عنوان واحد — التقاط *rest، بأي عمق كان.",
      template: ~S"""
      <article class="rounded-card border border-line bg-white px-7 py-8">
        <p class="text-[12px] font-bold uppercase tracking-[0.18em] text-accent">الدليل</p>
        <h1 id="handbook-rest" class="mt-3 font-display text-[26px] font-bold tracking-[-0.03em] text-ink">
          {@query_params["rest"]}
        </h1>
        <p class="mt-3 max-w-[620px] text-[13.5px] leading-relaxed text-ink-soft">
          التقاط rest يأخذ ما تبقى من العنوان كله، فيجيب صف واحد عن شجرة كاملة منها.
        </p>
        <ul class="mt-6 space-y-2 text-[13px]">
          <li :for={rest <- ["getting-started/install", "getting-started/first-page", "recipes/seo"]}>
            <.link
              navigate={site_path("/:lang/handbook/*rest", %{"lang" => @page.language, "rest" => rest})}
              class="font-medium text-accent hover:underline"
            >
              /handbook/{rest}
            </.link>
          </li>
        </ul>
      </article>
      """
    }
  end

  defp terms do
    %{
      name: "Terms",
      title: "Terms",
      path: "/:lang/terms",
      section: "main",
      description: "The other legal page, beside the starter site's privacy one.",
      format: :heex,
      template: ~S"""
      <article class="rounded-card border border-line bg-white p-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">Terms</h1>
        <p class="mt-4 text-[15px] leading-relaxed text-ink-soft">
          Placeholder text for the page every site needs and nobody reads. Say what you promise and
          what you do not.
        </p>
        <p class="mt-8 text-[13px]">
          <.link navigate={site_path("/:lang/privacy", @page.language)} class="font-bold text-accent">
            Privacy →
          </.link>
        </p>
      </article>
      """,
      translations: %{"ar" => terms_ar()}
    }
  end

  defp terms_ar do
    %{
      title: "شروط الاستخدام",
      description: "صفحة قانونية أخرى، بجانب صفحة الخصوصية في الموقع المبدئي.",
      template: ~S"""
      <article class="rounded-card border border-line bg-white p-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">شروط الاستخدام</h1>
        <p class="mt-4 text-[15px] leading-relaxed text-ink-soft">
          نص نائب لصفحة يحتاجها كل موقع ولا يقرؤها أحد. قل ما تلتزم به
          وما لا تلتزم به.
        </p>
        <p class="mt-8 text-[13px]">
          <.link navigate={site_path("/:lang/privacy", @page.language)} class="font-bold text-accent">
            الخصوصية ←
          </.link>
        </p>
      </article>
      """
    }
  end

  # A PAGE THAT IS SWITCHED OFF answers the site's own 404 rather than disappearing from the admin,
  # and a developer needs one of each to tell the two apart.
  defp coming_soon do
    %{
      name: "Coming soon",
      title: "Coming soon",
      path: "/:lang/coming-soon",
      section: "main",
      description: "Inactive on purpose — it must answer this site's 404.",
      format: :heex,
      active: false,
      template: ~S"""
      <article class="rounded-card border border-line bg-white p-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">Coming soon</h1>
        <p class="mt-4 text-[15px] text-ink-soft">
          If you are reading this, the page was published. It is seeded switched off.
        </p>
      </article>
      """,
      translations: %{"ar" => coming_soon_ar()}
    }
  end

  defp coming_soon_ar do
    %{
      title: "قريبًا",
      description: "معطّلة عمدًا — يجب أن تُظهر 404 هذا الموقع.",
      template: ~S"""
      <article class="rounded-card border border-line bg-white p-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">قريبًا</h1>
        <p class="mt-4 text-[15px] text-ink-soft">
          إذا كنت تقرأ هذا النص فهذا يعني أن الصفحة منشورة. هذه الصفحة معطّلة منذ البداية
          عن قصد.
        </p>
      </article>
      """
    }
  end

  # A PAGE OUTSIDE `/:lang` MODE. Every other page on every seeded site is written as `/:lang/...`,
  # answering whatever languages its site names, so nothing here had ever exercised the other half of
  # `MishkaCmsCore.Runtime.Languages` — a literal path with no `lang` capture at all, in one language
  # only, offered no translation and not swapped by the language switcher. One is enough to develop
  # against; `MishkaCmsCore.Dev.Seeds.seed_page_translations/3` reads `Languages.captures?/1` on this
  # page's path the same way the runtime does, and leaves it alone for exactly that reason.
  defp no_language do
    %{
      name: "No language",
      title: "No language",
      path: "/no-lang",
      section: "main",
      description: "A literal address outside /:lang mode — no language capture, no translation.",
      format: :heex,
      template: ~S"""
      <article class="rounded-card border border-line bg-white p-8">
        <h1 class="font-display text-[26px] font-bold tracking-[-0.03em] text-ink">No language</h1>
        <p class="mt-4 text-[15px] leading-relaxed text-ink-soft">
          Every other page here answers at <code>/:lang/...</code>. This one answers at
          <code>/no-lang</code> only — no language capture, so it is served in whatever its own
          language column says and offered no translation.
        </p>
      </article>
      """
    }
  end
end
