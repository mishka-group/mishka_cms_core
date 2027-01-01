# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_cms_core/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaCmsCore.Runtime.Media do
  @moduledoc """
  Manages media files (images, videos, audio, documents) in the MishkaCMS runtime system with full versioning support.

  This resource represents media files that can be uploaded and managed within the CMS.
  Each media file belongs to a specific site and can be categorized. The resource supports
  various media types including images, videos, audio and documents with metadata tracking
  such as dimensions, file format, size, and featured status.

  Media files feature full version control through PaperTrail integration, tracking all changes
  with snapshot-based history and the ability to restore previous versions. The resource
  implements soft deletion via archival and provides comprehensive metadata management
  including dimensions, file type, format, and categorization.

  Database-level constraints ensure data integrity with name validation, size checks,
  and prevention of modifications to archived media. Multi-tenant isolation ensures
  media files are properly segregated between sites. The resource provides extensive API actions
  for external integrations and maintains complete audit trails of all modifications including
  actor tracking and action recording.

  The admin table's preview cell paints a type glyph behind the thumbnail and names the admin
  bundle's `MediaThumb` hook, which hides an image whose file has gone so the glyph is what you see.
  The `onerror=` attribute that used to do it is refused by an enforced Content-Security-Policy,
  which has no nonce or hash for an event handler. See `MishkaGervaz.Table.Templates.MediaGallery`.
  """
  use Ash.Resource,
    otp_app: :mishka_cms_core,
    domain: MishkaCmsCore.Runtime,
    data_layer: AshPostgres.DataLayer,
    extensions: [
      AshArchival.Resource,
      AshPaperTrail.Resource,
      AshJsonApi.Resource,
      MishkaGervaz.Resource,
      GuardedStruct.AshResource
    ],
    notifiers: [Ash.Notifier.PubSub, MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook],
    authorizers: [Ash.Policy.Authorizer]

  require Ash.Query
  import Phoenix.Component, only: [sigil_H: 2]
  import MishkaGervaz.UIAdapters.Tailwind, only: [copy_button: 1]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext
  alias MishkaCmsCore.Runtime.Helpers, as: RuntimeHelpers
  alias MishkaCmsCore.Runtime.FileSignature
  alias MishkaCmsCore.Runtime.Media.{Derivatives, Inspect, Storage}
  alias MishkaCmsCore.Runtime.Resources.Changes
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Templates.SiteCell

  @type_badge %{
    colors: %{
      "videos" => "bg-[#f1edfb] text-[#7a5bd0]",
      "audio" => "bg-[#fbf1df] text-[#a5691a]",
      "images" => "bg-[#eaf1fb] text-[#3a6cb5]",
      "documents" => "bg-[#eaf6ee] text-[#177a53]"
    },
    labels: %{
      "videos" => dgettext_noop("mishka_gervaz", "Video"),
      "audio" => dgettext_noop("mishka_gervaz", "Audio"),
      "images" => dgettext_noop("mishka_gervaz", "Image"),
      "documents" => dgettext_noop("mishka_gervaz", "Document")
    },
    default_color: "bg-[#f2f1ec] text-[#8a877f]"
  }

  @admin_fields [
    :name,
    :type,
    :size,
    :format,
    :featured,
    :relative_path,
    :description,
    :site_id,
    :media_category_id
  ]

  # WHERE THE FILE LIVES IS THE SERVER'S TO SAY. `relative_path` is written by an upload, into the
  # site's own folder, and every storage function below moves, reads or deletes the file it names —
  # so an edit may not repoint it, at another site's file or out of the folder with `..`. An edit
  # also never moves a row to another site. A create takes it from the server alone too, as the
  # private argument `stored_path` (see `:create`). What the picture itself says (`dimensions`) is
  # measured from the file, never typed: the private argument `picture`, see `put_picture/2`. So
  # are its `type`, `size` and `format`: an edit takes a new file to change them
  # (`ProcessFileUpload`), never a typed value.
  @editable_fields @admin_fields -- [:site_id, :relative_path, :type, :size, :format]

  postgres do
    table "media"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end

    base_filter_sql "(archived_at IS NULL)"

    custom_indexes do
      index [:type]
      index [:format]
      index [:featured]
      # A folder's files are read by their folder, a master's across every site.
      index [:media_category_id], all_tenants?: true
    end

    check_constraints do
      check_constraint :name, "name_length_check",
        check: "length(name) >= 1 AND length(name) <= 255",
        message: dgettext_noop("errors", "Name must be between 1 and 255 characters.")

      check_constraint :size, "size_positive_check",
        check: "size > 0",
        message: dgettext_noop("errors", "Size must be greater than 0.")

      check_constraint :name, "no_empty_name",
        check: "name != ''",
        message: dgettext_noop("errors", "Name cannot be empty.")
    end

    custom_statements do
      statement :prevent_archived_media_updates_function do
        up """
        CREATE OR REPLACE FUNCTION prevent_archived_media_updates()
        RETURNS TRIGGER AS $$
        BEGIN
          -- Allow unarchiving (archived_at: NOT NULL -> NULL)
          IF OLD.archived_at IS NOT NULL AND NEW.archived_at IS NULL THEN
            RETURN NEW;
          END IF;

          -- Prevent other updates on archived records
          IF OLD.archived_at IS NOT NULL THEN
            RAISE EXCEPTION 'Cannot update archived media'
              USING ERRCODE = 'check_violation';
          END IF;

          RETURN NEW;
        END;
        $$ LANGUAGE plpgsql;
        """

        down "DROP FUNCTION IF EXISTS prevent_archived_media_updates();"
      end

      statement :prevent_archived_media_updates_trigger do
        up """
        CREATE TRIGGER prevent_archived_media_updates_trigger
          BEFORE UPDATE ON media
          FOR EACH ROW
          EXECUTE FUNCTION prevent_archived_media_updates();
        """

        down "DROP TRIGGER IF EXISTS prevent_archived_media_updates_trigger ON media;"
      end
    end
  end

  archive do
    exclude_read_actions [
      :archived,
      :get_archived,
      :master_get_archived,
      :master_get,
      :master_archived
    ]

    exclude_destroy_actions [:permanent_destroy, :master_permanent_destroy]
  end

  paper_trail do
    primary_key_type :uuid_v7
    change_tracking_mode :snapshot
    store_action_name? true
    store_action_inputs? true
    ignore_attributes [:inserted_at, :updated_at, :archived_at, :storage_provider, :storage_key]
    ignore_actions [:unarchive, :master_unarchive, :permanent_destroy, :master_permanent_destroy]
    attributes_as_attributes [:site_id]
    create_version_on_destroy? true
    only_when_changed? true
    relationship_opts public?: true

    # The version stays, with no author, when the account that made it is deleted.
    belongs_to_actor :user, MishkaCmsCore.Accounts.User,
      domain: MishkaCmsCore.Accounts,
      on_delete: :nilify

    version_extensions authorizers: [Ash.Policy.Authorizer]
    mixin {MishkaCmsCore.Runtime.Resources.Mixins.MediaPaperTrailMixin, :postgres, []}
  end

  json_api do
    type "media"
  end

  mishka_gervaz do
    table do
      identity do
        name :media
        route "/admin/dashboard/runtime/medias"
        stream_name :media
      end

      # THE FOLDER A CARD NAMES IS THE WHOLE PATH TO IT, `photos / 2024`: a search at the top
      # level looks through every folder, and a file's folder name alone does not say which of two
      # "covers" it is in. The gallery card reads `media_category`, so `:folder` is handed to it
      # under that name.
      source do
        preload do
          always [:archived_data_url]
          tenant folder: :media_category
          master [:site, site_folder: :media_category]
        end
      end

      presentation do
        template MishkaGervaz.Table.Templates.MediaGallery

        switchable_templates [
          MishkaGervaz.Table.Templates.MediaGallery,
          MishkaGervaz.Table.Templates.Table
        ]

        template_options columns: 3
      end

      columns do
        column :relative_path do
          static true

          requires [
            :relative_path,
            :site_id,
            :archived_at,
            :type,
            :archived_data_url
          ]

          sortable false
          label fn -> dgettext("mishka_gervaz", "Image") end
          visible fn state -> state.template.name() == :media_gallery end

          render fn record ->
            relative_path = record[:relative_path]
            archived_at = record[:archived_at]
            is_image = record[:type] == :images

            cond do
              is_nil(archived_at) and is_image ->
                MishkaCmsCore.Runtime.Media.Derivatives.url(relative_path, :thumb)

              is_nil(archived_at) ->
                relative_path

              archived_at && is_image ->
                record[:archived_data_url]

              true ->
                nil
            end
          end

          ui do
            type :image
          end
        end

        column :gallery_name do
          static true
          requires [:name, :format]
          sortable false
          visible fn state -> state.template.name() == :media_gallery end

          render fn record ->
            "#{record[:name]}.#{record[:format]}"
          end
        end

        column :gallery_size do
          static true
          requires [:size]
          sortable false
          visible fn state -> state.template.name() == :media_gallery end

          render fn record ->
            MishkaGervaz.Helpers.format_filesize(record[:size])
          end
        end

        column :thumbnail do
          static true

          requires [
            :id,
            :relative_path,
            :site_id,
            :format,
            :type,
            :archived_at,
            :updated_at,
            :archived_data_url
          ]

          position :first
          sortable false
          label fn -> dgettext("mishka_gervaz", "Preview") end
          visible fn state -> state.template.name() == :table end

          ui do
            width "70px"
          end

          render fn record ->
            is_image = record[:type] == :images
            format = record[:format]
            archived_at = record[:archived_at]
            relative_path = record[:relative_path]
            updated_at = record[:updated_at]

            path =
              cond do
                is_nil(archived_at) ->
                  MishkaCmsCore.Runtime.Media.Derivatives.url(relative_path, :tiny, v: updated_at)

                archived_at && is_image ->
                  record[:archived_data_url]

                true ->
                  relative_path
              end

            icon_class =
              case format do
                f when f in ~w(mp4 webm mov) -> "hero-video-camera"
                f when f in ~w(mp3 m4a wav ogg) -> "hero-musical-note"
                "pdf" -> "hero-document-text"
                f when f in ~w(xls xlsx csv) -> "hero-table-cells"
                f when f in ~w(zip rar 7z) -> "hero-archive-box"
                _ -> "hero-document"
              end

            assigns = %{id: record[:id], path: path, is_image: is_image, icon_class: icon_class}

            ~H"""
            <div
              id={"media-thumb-#{@id}"}
              phx-hook="MediaThumb"
              class="relative grid size-11 place-items-center overflow-hidden rounded-[10px] bg-[#faf9f6] ring-1 ring-[#f0efea]"
            >
              <span class={[if(@is_image, do: "hero-photo", else: @icon_class), "size-5 text-[#c3c0b8]"]}></span>
              <img
                :if={@is_image && @path}
                src={@path}
                alt=""
                class="absolute inset-0 size-11 rounded-[10px] object-cover"
              />
            </div>
            """
          end
        end

        column :name do
          static true
          requires [:id, :name, :featured]
          sortable true
          sort_field [:name]
          label fn -> dgettext("mishka_gervaz", "Name") end
          visible fn state -> state.template.name() == :table end

          ui do
            width "minmax(170px,1.5fr)"
          end

          render fn record ->
            short_id = String.slice(record.id, 0, 8) <> "…" <> String.slice(record.id, -4, 4)

            assigns = %{
              name: record.name,
              id: record.id,
              short_id: short_id,
              featured: record.featured
            }

            ~H"""
            <div class="flex min-w-0 items-center gap-[9px]">
              <svg
                :if={@featured}
                width="15"
                height="15"
                viewBox="0 0 24 24"
                fill="#e6b422"
                stroke="#e6b422"
                stroke-width="1.4"
                stroke-linejoin="round"
                class="shrink-0"
              >
                <path d="M12 3l2.6 5.3 5.9.9-4.3 4.1 1 5.8L12 16.9 6.8 19.2l1-5.8L3.5 9.2l5.9-.9z" />
              </svg>
              <div class="min-w-0">
                <div class="truncate text-[13px] font-semibold text-[#17161a]">{@name}</div>
                <div class="mt-[2px] flex items-center gap-[5px]">
                  <span class="font-['Space_Grotesk'] text-[10.5px] font-medium text-[#a8a5a0]">{@short_id}</span>
                  <.copy_button
                    id={"media-id-copy-#{@id}"}
                    value={@id}
                    label={dgettext("mishka_gervaz", "Copy media ID")}
                  />
                </div>
              </div>
            </div>
            """
          end
        end

        column :type do
          sortable true
          label fn -> dgettext("mishka_gervaz", "Type") end
          visible fn state -> state.template.name() == :table end

          ui do
            type :badge
            extra @type_badge
            width "110px"
          end
        end

        column :format do
          sortable true
          label fn -> dgettext("mishka_gervaz", "Format") end
          visible fn state -> state.template.name() == :table end

          ui do
            width "90px"
          end

          render fn value ->
            assigns = %{format: value}

            ~H"""
            <span class="inline-flex items-center rounded-[6px] bg-[#f4f3ee] px-[8px] py-[3px] font-['Space_Grotesk'] text-[10px] font-bold uppercase tracking-[0.03em] text-[#6d6a63]">
              {@format}
            </span>
            """
          end
        end

        column :size do
          sortable true
          label fn -> dgettext("mishka_gervaz", "Size") end
          visible fn state -> state.template.name() == :table end

          ui do
            width "90px"
          end

          format &MishkaGervaz.Helpers.format_filesize/1
        end

        column :category_info do
          static true
          requires [:media_category_id, :folder, :site_folder]
          label fn -> dgettext("mishka_gervaz", "Folder") end

          ui do
            width "minmax(140px,1.4fr)"
          end

          render fn record ->
            assigns = %{folder: MishkaCmsCore.Runtime.Media.folder_of(record)}

            ~H"""
            <span
              :if={@folder}
              class="inline-flex max-w-[150px] items-center gap-[6px] truncate rounded-[7px] bg-[#f4f3ef] px-[9px] py-[4px] text-[11px] font-semibold text-[#6d6a63]"
            >
              <span class="size-[6px] shrink-0 rounded-[2px] bg-[#a8a5a0]"></span>
              <span class="truncate" dir="auto">{@folder.name}</span>
            </span>
            <span :if={!@folder} class="text-[11px] font-medium italic text-[#a8a5a0]">
              {dgettext("mishka_gervaz", "Top level")}
            </span>
            """
          end
        end

        column :site do
          source {:site, :name}
          label &SiteCell.label/0
          visible fn state -> state.template.name() == :table and SiteCell.shown?(state) end

          ui do
            type :site
            width "130px"
          end
        end

        column :inserted_at,
          sortable: true,
          visible: false,
          label: fn -> dgettext("mishka_gervaz", "Created") end
      end

      filters do
        filter :search, :text do
          fields [:name, :description]

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
          end
        end

        filter :site_id, :relation do
          mode :search_multi
          display_field :name
          search_field :name
          min_chars 1
          page_size 15
          restricted true

          ui do
            label fn -> dgettext("mishka_gervaz", "Site") end
            placeholder fn -> dgettext("mishka_gervaz", "Search sites...") end
          end
        end

        filter :type, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Images"), :images},
              {dgettext("mishka_gervaz", "Videos"), :videos},
              {dgettext("mishka_gervaz", "Audio"), :audio},
              {dgettext("mishka_gervaz", "Documents"), :documents}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Type") end
            prompt dgettext_noop("mishka_gervaz", "All types")
          end
        end

        filter :featured, :boolean do
          ui do
            label fn -> dgettext("mishka_gervaz", "Featured Only") end
          end
        end

        filter :media_category_id, :relation do
          display_field fn folder, state ->
            label = MishkaCmsCore.Runtime.MediaCategory.picker_label(folder)
            if state.master_user?, do: "#{label} - #{folder.site.name}", else: label
          end

          search_field :name
          mode :search
          min_chars 1
          page_size 15
          depends_on :site_id

          preload do
            always [:site, :path_label]
          end

          load fn query, state ->
            site_id =
              if state.master_user? do
                case Map.get(state.filter_values, :site_id) do
                  ids when is_list(ids) and ids != [] -> ids
                  id when is_binary(id) and id != "" -> id
                  _ -> nil
                end
              else
                Map.get(state.current_user || %{}, :site_id)
              end

            case site_id do
              nil ->
                query

              ids when is_list(ids) ->
                Ash.Query.filter(query, site_id in ^ids)

              id when is_binary(id) ->
                Ash.Query.filter(query, site_id == ^id)
            end
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Folder") end
            placeholder fn -> dgettext("mishka_gervaz", "Search folders...") end
            disabled_prompt fn -> dgettext("mishka_gervaz", "Select Site first") end
          end
        end
      end

      row_actions do
        # THE EDITOR'S OWN ACTION. The builder's Assets sheet mounts this same gallery; the only
        # thing it needs that the Media page does not is "put this file in the attribute I came
        # from". It is hidden everywhere else, because an action that cannot do anything reads as
        # one that is broken.
        #
        # `editor_pick_node` is prefixed deliberately: Gervaz turns any path param whose name
        # matches a resource attribute into an equality filter, and this one must filter nothing.
        # (`site_id` rides in the same map for the opposite reason — there the filter IS the point.)
        action :use_in_editor do
          type :event
          event "use_media"
          visible fn _record, state -> is_binary(state.path_params[:editor_pick_node]) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Use") end
            icon "hero-arrow-down-on-square"
          end
        end

        action :preview do
          type :event
          event "preview"

          ui do
            label fn -> dgettext("mishka_gervaz", "Preview") end
            icon "hero-eye"
          end
        end

        # The Media page answers it with a folder browser, `{:row_action, "move_media", …}`; the
        # builder's Assets sheet draws its own templates and has none, so it is not drawn there.
        action :move do
          type :event
          event "move_media"

          visible fn _record, state ->
            state.archive_status == :active and
              state.template.name() in [:media_gallery, :table]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Move") end
            icon "hero-folder-arrow-down"
          end
        end

        action :edit do
          type :edit
          visible :active

          js fn _record ->
            Phoenix.LiveView.JS.focus(to: "#media-upload-card")
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Edit") end
            icon "hero-pencil"
          end
        end

        action :toggle_featured do
          type :update
          action {:master_toggle_featured, :toggle_featured}
          visible :active

          ui do
            label fn -> dgettext("mishka_gervaz", "Toggle Featured") end
            icon "hero-star"
          end
        end

        action :delete do
          type :destroy

          confirm fn record ->
            dgettext("mishka_gervaz", "Archive the file “{$name}”?",
              name: RuntimeHelpers.short(record.name)
            )
          end

          visible :active

          ui do
            label fn -> dgettext("mishka_gervaz", "Archive") end
            icon "hero-archive-box"
          end
        end

        action :restore do
          type :unarchive
          visible :archived

          ui do
            label fn -> dgettext("mishka_gervaz", "Restore") end
            icon "hero-arrow-uturn-left"
          end
        end

        action :permanent_delete do
          type :permanent_destroy

          confirm fn record ->
            dgettext(
              "mishka_gervaz",
              "Permanently delete the file “{$name}”? This cannot be undone.",
              name: RuntimeHelpers.short(record.name)
            )
          end

          visible :archived

          ui do
            label fn -> dgettext("mishka_gervaz", "Delete Permanently") end
            icon "hero-trash"
          end
        end
      end

      bulk_actions do
        action :archive,
          type: :destroy,
          confirm: [
            title: fn
              nil ->
                dgettext("mishka_gervaz", "Archive selected media files?")

              count ->
                dgettext(
                  "mishka_gervaz",
                  ".input {$count :number}\n.match $count\none {{Archive the selected file?}}\n* {{Archive {$count} selected files?}}",
                  count: count
                )
            end,
            tone: :warn,
            confirm_label: fn _count -> dgettext("mishka_gervaz", "Archive") end
          ],
          visible: :active

        action :unarchive,
          type: :unarchive,
          confirm: [
            title: fn
              nil ->
                dgettext("mishka_gervaz", "Restore selected media files?")

              count ->
                dgettext(
                  "mishka_gervaz",
                  ".input {$count :number}\n.match $count\none {{Restore the selected file?}}\n* {{Restore {$count} selected files?}}",
                  count: count
                )
            end,
            tone: :info,
            confirm_label: fn _count -> dgettext("mishka_gervaz", "Restore") end
          ],
          visible: :archived

        action :permanent_destroy,
          type: :permanent_destroy,
          confirm: [
            title: fn
              nil ->
                dgettext("mishka_gervaz", "Permanently delete selected files?")

              count ->
                dgettext(
                  "mishka_gervaz",
                  ".input {$count :number}\n.match $count\none {{Permanently delete the selected file?}}\n* {{Permanently delete {$count} selected files?}}",
                  count: count
                )
            end,
            body: fn _count -> dgettext("mishka_gervaz", "This action cannot be undone.") end,
            tone: :danger,
            confirm_label: fn _count -> dgettext("mishka_gervaz", "Delete permanently") end
          ],
          visible: :archived

        action :toggle_featured do
          handler {:master_toggle_featured, :toggle_featured}
          visible :active

          ui do
            label fn -> dgettext("mishka_gervaz", "Toggle Featured") end
            icon "hero-star"
          end
        end
      end

      row do
        class do
          apply fn record ->
            if record.featured, do: "bg-[#fdf9ec]", else: nil
          end
        end
      end

      realtime do
        prefix "media"
      end

      url_sync do
        mode :bidirectional
        params [:filters, :sort, :page, :search, :template]
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No media files found"),
                  icon: "hero-photo"

      # A GLOBAL DOCUMENT IS RENDERED BY EVERY SITE, so the visual editor offers it only files of sites
      # that are up: a file of an inactive or offline site would not load for anyone else. The editor
      # asks with `editor_open_only` in `path_params`, which matches no attribute and filters nothing
      # on its own.
      hooks do
        on_load fn query, state ->
          if state.path_params[:editor_open_only] do
            open = MishkaCmsCore.Runtime.SiteAvailability.open_site_ids()
            {:cont, Ash.Query.filter(query, site_id in ^open)}
          else
            {:cont, query}
          end
        end
      end
    end

    form do
      identity do
        name :media_form
      end

      source do
        actions do
          create {:master_form_upload, :form_upload}
        end

        preload do
          tenant [:media_category]
          master master_media_category: :media_category
        end
      end

      fields do
        field :site_id, :relation do
          show_on :create
          restricted true
          required true
          display_field :name
          search_field :name
          mode :search

          ui do
            label fn -> dgettext("mishka_gervaz", "Site") end
            placeholder fn -> dgettext("mishka_gervaz", "Select site...") end
          end
        end

        field :media_category_id, :relation do
          display_field &MishkaCmsCore.Runtime.MediaCategory.picker_label/1
          search_field :name
          mode :search
          depends_on :site_id
          load &MishkaCmsCore.Runtime.MediaCategory.offer/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Folder") end
            placeholder fn -> dgettext("mishka_gervaz", "Search folders...") end
          end
        end

        field :description, :textarea do
          show_on :update

          ui do
            label fn -> dgettext("mishka_gervaz", "Description") end
            rows 3
            span 2
          end
        end

        field :featured, :checkbox do
          ui do
            label fn -> dgettext("mishka_gervaz", "Featured") end
          end
        end

        field :name, :text do
          show_on :update
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
          end
        end

        # Shown, never sent, as `size`, `format` and `relative_path`: read from the file.
        field :type, :select do
          show_on :update
          readonly true

          options fn ->
            [
              {dgettext("mishka_gervaz", "Images"), :images},
              {dgettext("mishka_gervaz", "Videos"), :videos},
              {dgettext("mishka_gervaz", "Audio"), :audio},
              {dgettext("mishka_gervaz", "Documents"), :documents}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Type") end
          end
        end

        field :size, :number do
          show_on :update
          readonly true

          ui do
            label fn -> dgettext("mishka_gervaz", "Size (bytes)") end
          end
        end

        field :format, :text do
          show_on :update
          readonly true

          ui do
            label fn -> dgettext("mishka_gervaz", "Format") end
          end
        end

        # Shown, never sent: the update actions do not accept it, and a new file is how it changes.
        field :relative_path, :text do
          show_on :update
          readonly true

          ui do
            label fn -> dgettext("mishka_gervaz", "Path") end
          end
        end
      end

      groups do
        group :upload_fields do
          fields [:site_id, :media_category_id, :featured, :name]

          ui do
            columns 3
            class ""
          end
        end

        group :edit_fields do
          fields [:description, :type, :size, :format, :relative_path]

          ui do
            columns 2
            class ""
          end
        end
      end

      uploads do
        # `audio/*` stands for `.m4a` and `.ogg`, see `accept/1`.
        upload :media_files do
          accept ~w(.jpg .jpeg .png .gif .webp .avif .heic .heif .mp4 .webm .mov .mp3 .wav audio/* .pdf .doc .docx .xls .xlsx .ppt .pptx .txt .md .markdown .csv .woff2)
          max_entries 1
          max_file_size 50_000_000
          style :dropzone

          existing fn record ->
            if record.relative_path do
              cache_buster =
                if record.updated_at, do: "?v=#{DateTime.to_unix(record.updated_at)}", else: ""

              [
                %{
                  filename: record.name,
                  id: record.id,
                  url: record.relative_path <> cache_buster,
                  type: record.type,
                  size: record.size,
                  format: record.format
                }
              ]
            else
              []
            end
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Files") end
          end
        end
      end

      presentation do
        features :all
      end

      events MishkaCmsCoreWeb.Live.Admin.CancelAsks

      # With it Cancel of an edit takes the file out of the form, which is a new upload again.
      hooks do
        on_cancel fn state -> state end
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim) validate(string, not_empty, min_len=1, max_len=255)"

    field :type, :atom, derives: "validate(atom, enum=Atom[images::videos::audio::documents])"

    field :size, :integer, derives: "validate(integer, min_len=1)"

    field :format, :string,
      derives: ~S|sanitize(trim, downcase) validate(string, regex=^[a-z0-9]+$)|

    field :featured, :boolean, derives: "validate(boolean)"

    field :relative_path, :string, derives: "sanitize(trim) validate(string, not_empty)"

    field :description, :string,
      derives: "sanitize(trim) validate(optional=[string, max_len=1000])"
  end

  field_policies do
    field_policy [:version_count, :latest_version, :recent_versions] do
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions, under: :surface}
    end

    field_policy :* do
      authorize_if always()
    end
  end

  actions do
    read :read do
      primary? true
      description "Reads the media files of the site the call is for"
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    default_accept @admin_fields

    # THE PATH COMES FROM WHOEVER STORED THE FILE, never from the request: `stored_path` is private,
    # so JSON:API and a form cannot set it and only server code passes it, as
    # `private_arguments: %{stored_path: path}` — `:upload`, `:master_upload`, the seeds and the
    # test generator. A caller naming `relative_path` is refused with `NoSuchInput`, so no row can
    # be made to name another site's file, or its own site's file under a second spelling.
    create :create do
      primary? true
      accept @admin_fields -- [:site_id, :relative_path]

      argument :stored_path, :string, public?: false, allow_nil?: false
      argument :stored_object, :map, public?: false, sensitive?: true
      argument :picture, :map, public?: false, default: %{}

      validate present(:name), message: dgettext_noop("errors", "Give the file a name.")

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      validate {MishkaCmsCore.Runtime.Resources.Validations.SameSiteReference,
                field: :media_category_id,
                resource: MishkaCmsCore.Runtime.MediaCategory,
                label: dgettext_noop("errors", "folder")}

      change &Ash.Changeset.force_change_attribute(&1, :site_id, &2.tenant)
      change set_attribute(:relative_path, arg(:stored_path))

      change fn changeset, _ ->
        Storage.stamp(changeset, Ash.Changeset.get_argument(changeset, :stored_object))
      end

      change fn changeset, _context ->
        MishkaCmsCore.Runtime.Media.put_picture(
          changeset,
          Ash.Changeset.get_argument(changeset, :picture)
        )
      end

      change Changes.InternalName

      description "Creates media for tenant users - requires tenant context, auto-assigns site_id"
    end

    create :master_create do
      accept @admin_fields -- [:relative_path]

      argument :stored_path, :string, public?: false, allow_nil?: false
      argument :stored_object, :map, public?: false, sensitive?: true
      argument :picture, :map, public?: false, default: %{}

      validate present(:name), message: dgettext_noop("errors", "Give the file a name.")
      validate present(:site_id), message: dgettext_noop("errors", "Pick a site.")

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      validate {MishkaCmsCore.Runtime.Resources.Validations.SameSiteReference,
                field: :media_category_id,
                resource: MishkaCmsCore.Runtime.MediaCategory,
                label: dgettext_noop("errors", "folder")}

      change fn changeset, _context ->
        site_id = Ash.Changeset.get_attribute(changeset, :site_id)
        Ash.Changeset.set_tenant(changeset, site_id)
      end

      change set_attribute(:relative_path, arg(:stored_path))

      change fn changeset, _ ->
        Storage.stamp(changeset, Ash.Changeset.get_argument(changeset, :stored_object))
      end

      change fn changeset, _context ->
        MishkaCmsCore.Runtime.Media.put_picture(
          changeset,
          Ash.Changeset.get_argument(changeset, :picture)
        )
      end

      change Changes.InternalName

      description "Creates media for master users - bypasses multi-tenancy, requires explicit site_id"
    end

    action :upload, :struct do
      description "Uploads a file and creates media record for tenant users"
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :file, Ash.Type.File, allow_nil?: false
      argument :original_filename, :string, allow_nil?: false
      argument :description, :string, allow_nil?: true
      argument :featured, :boolean, allow_nil?: true, default: false
      argument :media_category_id, :uuid, allow_nil?: true

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      run fn input, context ->
        category_id = input.arguments[:media_category_id]

        file = Map.put(input.arguments, :site_id, context.tenant)

        with {:ok, file_info} <- validate_and_process_file(file),
             {:ok, stored} <- store_upload(file_info, context.tenant, category_id) do
          attrs = %{
            name: file_info.name,
            type: file_info.type,
            size: file_info.size,
            format: file_info.format,
            description: input.arguments[:description],
            featured: input.arguments[:featured] || false,
            media_category_id: category_id
          }

          MishkaCmsCore.Runtime.Media
          |> Ash.Changeset.for_create(:create, attrs,
            actor: context.actor,
            tenant: context.tenant,
            private_arguments: Storage.arguments(stored, file_info.picture)
          )
          |> Ash.create()
          |> keep_file_if_created(stored)
        end
      end
    end

    action :master_upload, :struct do
      description "Uploads a file and creates media record for master users - requires site_id"
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :file, Ash.Type.File, allow_nil?: false
      argument :original_filename, :string, allow_nil?: false
      argument :site_id, :uuid, allow_nil?: false
      argument :description, :string, allow_nil?: true
      argument :featured, :boolean, allow_nil?: true, default: false
      argument :media_category_id, :uuid, allow_nil?: true

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      run fn input, context ->
        site_id = input.arguments.site_id
        category_id = input.arguments[:media_category_id]

        file = Map.put(input.arguments, :site_id, site_id)

        with {:ok, file_info} <- validate_and_process_file(file),
             {:ok, stored} <- store_upload(file_info, site_id, category_id) do
          attrs = %{
            name: file_info.name,
            type: file_info.type,
            size: file_info.size,
            format: file_info.format,
            site_id: site_id,
            description: input.arguments[:description],
            featured: input.arguments[:featured] || false,
            media_category_id: category_id
          }

          MishkaCmsCore.Runtime.Media
          |> Ash.Changeset.for_create(:master_create, attrs,
            actor: context.actor,
            private_arguments: Storage.arguments(stored, file_info.picture)
          )
          |> Ash.create()
          |> keep_file_if_created(stored)
        end
      end
    end

    action :upload_content, :struct do
      description "Uploads a file sent as base64 text, at most 10 MB once decoded, and creates its media record on the site. original_filename names it and decides its type; the file is checked as an upload is, its first bytes against its extension and a picture's metadata as the site's privacy setting says."
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :content, :string,
        allow_nil?: false,
        sensitive?: true,
        constraints: [min_length: 4, max_length: 13_981_016, trim?: false]

      argument :original_filename, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 255]

      argument :description, :string, constraints: [max_length: 2000]
      argument :featured, :boolean, default: false
      argument :media_category_id, :uuid

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}
      run {MishkaCmsCore.Runtime.Resources.Actions.MediaContent, upload: :upload}
    end

    action :master_upload_content, :struct do
      description "Uploads a file sent as base64 text onto one site (site_id), as upload_content does (master only)."
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :content, :string,
        allow_nil?: false,
        sensitive?: true,
        constraints: [min_length: 4, max_length: 13_981_016, trim?: false]

      argument :original_filename, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 255]

      argument :site_id, :uuid, allow_nil?: false
      argument :description, :string, constraints: [max_length: 2000]
      argument :featured, :boolean, default: false
      argument :media_category_id, :uuid

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      run {MishkaCmsCore.Runtime.Resources.Actions.MediaContent, upload: :master_upload}
    end

    action :upload_from_url, :struct do
      description "Downloads a file from an https address, at most 10 MB, and creates its media record on the site. The address must reach a public server: one inside a private network, a redirect to one, or an answer that is too large, too slow or not the kind of file its name says is refused before anything is stored. original_filename names it and decides its type (by default the last part of the address); the file is then checked as an upload is."
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :url, :string, allow_nil?: false, constraints: [min_length: 9, max_length: 2048]
      argument :original_filename, :string, constraints: [min_length: 3, max_length: 255]
      argument :description, :string, constraints: [max_length: 2000]
      argument :featured, :boolean, default: false
      argument :media_category_id, :uuid

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}
      run {MishkaCmsCore.Runtime.Resources.Actions.MediaContent, upload: :upload}
    end

    action :master_upload_from_url, :struct do
      description "Downloads a file from an https address onto one site (site_id), as upload_from_url does (master only)."
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :url, :string, allow_nil?: false, constraints: [min_length: 9, max_length: 2048]
      argument :original_filename, :string, constraints: [min_length: 3, max_length: 255]
      argument :site_id, :uuid, allow_nil?: false
      argument :description, :string, constraints: [max_length: 2000]
      argument :featured, :boolean, default: false
      argument :media_category_id, :uuid

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      run {MishkaCmsCore.Runtime.Resources.Actions.MediaContent, upload: :master_upload}
    end

    action :replace_content, :struct do
      description "Replaces the file of the media record id with a file sent as base64 text, at most 10 MB once decoded. The address and the name stay; the extension may change. original_filename decides the type; the file is checked as an upload is, and the previous version is removed once the change is saved."
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :id, :uuid, allow_nil?: false

      argument :content, :string,
        allow_nil?: false,
        sensitive?: true,
        constraints: [min_length: 4, max_length: 13_981_016, trim?: false]

      argument :original_filename, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 255]

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}
      run {MishkaCmsCore.Runtime.Resources.Actions.MediaContent, replace: {:read, :update}}
    end

    action :master_replace_content, :struct do
      description "Replaces the file of the media record id on any site with a file sent as base64 text, as replace_content does (master only)."
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :id, :uuid, allow_nil?: false

      argument :content, :string,
        allow_nil?: false,
        sensitive?: true,
        constraints: [min_length: 4, max_length: 13_981_016, trim?: false]

      argument :original_filename, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 255]

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      run {MishkaCmsCore.Runtime.Resources.Actions.MediaContent,
           replace: {:master_get, :master_update}}
    end

    action :replace_from_url, :struct do
      description "Replaces the file of the media record id with a file downloaded from an https address, at most 10 MB, checked as upload_from_url checks it. The address and the name stay; the extension may change. original_filename decides the type (by default the last part of the address)."
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :id, :uuid, allow_nil?: false
      argument :url, :string, allow_nil?: false, constraints: [min_length: 9, max_length: 2048]
      argument :original_filename, :string, constraints: [min_length: 3, max_length: 255]

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}
      run {MishkaCmsCore.Runtime.Resources.Actions.MediaContent, replace: {:read, :update}}
    end

    action :master_replace_from_url, :struct do
      description "Replaces the file of the media record id on any site with a file downloaded from an https address, as replace_from_url does (master only)."
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :id, :uuid, allow_nil?: false
      argument :url, :string, allow_nil?: false, constraints: [min_length: 9, max_length: 2048]
      argument :original_filename, :string, constraints: [min_length: 3, max_length: 255]

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      run {MishkaCmsCore.Runtime.Resources.Actions.MediaContent,
           replace: {:master_get, :master_update}}
    end

    create :form_upload do
      description "Creates media from file upload via form for tenant users"
      accept [:description, :featured, :media_category_id]

      argument :media_files, {:array, :map}, allow_nil?: true

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      validate {MishkaCmsCore.Runtime.Resources.Validations.SameSiteReference,
                field: :media_category_id,
                resource: MishkaCmsCore.Runtime.MediaCategory,
                label: dgettext_noop("errors", "folder")}

      change &Ash.Changeset.force_change_attribute(&1, :site_id, &2.tenant)
      change {MishkaCmsCore.Runtime.Resources.Changes.ProcessFileUpload, []}
      change Changes.InternalName
    end

    create :master_form_upload do
      description "Creates media from file upload via form for master users - bypasses multi-tenancy"
      multitenancy :bypass
      accept [:description, :featured, :media_category_id, :site_id]

      argument :media_files, {:array, :map}, allow_nil?: true

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      validate {MishkaCmsCore.Runtime.Resources.Validations.SameSiteReference,
                field: :media_category_id,
                resource: MishkaCmsCore.Runtime.MediaCategory,
                label: dgettext_noop("errors", "folder")}

      change fn changeset, _context ->
        site_id = Ash.Changeset.get_attribute(changeset, :site_id)
        Ash.Changeset.set_tenant(changeset, site_id)
      end

      change {MishkaCmsCore.Runtime.Resources.Changes.ProcessFileUpload, []}
      change Changes.InternalName
    end

    update :update do
      primary? true
      require_atomic? false
      transaction? true
      accept @editable_fields

      argument :media_files, {:array, :map}, allow_nil?: true

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      validate {MishkaCmsCore.Runtime.Resources.Validations.SameSiteReference,
                field: :media_category_id,
                resource: MishkaCmsCore.Runtime.MediaCategory,
                label: dgettext_noop("errors", "folder")}

      validate absent(:archived_at) do
        message dgettext_noop("errors", "Cannot edit archived media. Please unarchive it first.")
      end

      change {MishkaCmsCore.Runtime.Resources.Changes.ProcessFileUpload, []}
      change Changes.InternalName

      description "Updates media for tenant users - requires tenant context, prevents site_id changes"
    end

    update :master_update do
      description "Updates media for master users - requires nil tenant context, prevents site_id changes"
      accept @editable_fields
      multitenancy :bypass
      require_atomic? false

      argument :media_files, {:array, :map}, allow_nil?: true

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      validate {MishkaCmsCore.Runtime.Resources.Validations.SameSiteReference,
                field: :media_category_id,
                resource: MishkaCmsCore.Runtime.MediaCategory,
                label: dgettext_noop("errors", "folder")}

      validate absent(:archived_at) do
        message dgettext_noop("errors", "Cannot edit archived media. Please unarchive it first.")
      end

      change {MishkaCmsCore.Runtime.Resources.Changes.ProcessFileUpload, []}
      change Changes.InternalName

      change fn changeset, _context ->
        Ash.Changeset.set_tenant(changeset, changeset.data.site_id)
      end
    end

    read :archived do
      description "Lists archived media within current tenant context"
      filter expr(not is_nil(archived_at))
      pagination offset?: true, default_limit: 20, max_page_size: 100, countable: true

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}
    end

    read :master_archived do
      multitenancy :bypass
      filter expr(not is_nil(archived_at))
      pagination offset?: true, default_limit: 20, max_page_size: 100, countable: true

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      description "Lists all archived media system-wide, bypassing tenant filtering"
    end

    read :get_archived do
      description "Retrieves single archived media for recovery or inspection (tenant users)"
      get? true
      filter expr(not is_nil(archived_at))

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}
    end

    read :master_get_archived do
      get? true
      multitenancy :bypass
      filter expr(not is_nil(archived_at))

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      description "Retrieves single archived media for recovery or inspection (master users)"
    end

    # EVERY SITE'S FILES, a switched-off site's included: a master manages an inactive site from the
    # dashboard like any other. The one place that must not offer them is the visual editor choosing a
    # file for a GLOBAL document, which every site renders — there the Media table's `on_load` keeps
    # only the sites that are up (`SiteAvailability.open_site_ids/0`).
    read :master_read do
      description "Reads media across every site, a switched-off site's included, for a master"
      multitenancy :bypass
      pagination offset?: true, default_limit: 20, max_page_size: 100, countable: true

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
    end

    read :master_get do
      multitenancy :bypass
      get? true
      description "Retrieves single media by ID, bypassing tenant filtering (master users)"

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
    end

    read :by_type do
      description "Filters media by type (images, videos, audio, documents)"
      argument :type, :atom, allow_nil?: false
      filter expr(type == ^arg(:type))
    end

    read :by_category do
      description "Lists all media in a specific category"
      argument :media_category_id, :uuid, allow_nil?: false
      filter expr(media_category_id == ^arg(:media_category_id))
    end

    # NOT a TODO — verified reachable-by-nobody, recorded so the next reader need not re-derive it.
    # The action itself is unguarded (`multitenancy :bypass`, no `require_master`), but: it is not a
    # JSON:API route; of the relationships using it as `read_action`, only the includable one goes
    # through a resource whose OWN policies run on the relationship load, and an anonymous
    # `?include=` there answers 403; and the in-app callers select it by pattern-matching
    # `%User{site_id: nil}`. The missing guard is defence-in-depth, not an open door.
    #
    # If this action is ever routed, or another `master_*` relationship is added to `includes`, that
    # reasoning stops holding and it needs
    # `validate {..., TenantContext, require_master: true}` first.
    read :read_any do
      description "Reads media bypassing tenant filtering (internal use)"
      multitenancy :bypass
      pagination offset?: true, default_limit: 20, max_page_size: 100, countable: true
    end

    read :get_any do
      description "Retrieves single media by ID, bypassing tenant filtering (internal use)"
      get? true
      multitenancy :bypass
    end

    destroy :destroy do
      description "Soft deletes media by archiving (tenant users)"
      primary? true
      require_atomic? false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      validate fn changeset, _context ->
        if changeset.data.archived_at do
          {:error,
           field: :archived_at, message: dgettext_noop("errors", "Media is already archived.")}
        else
          :ok
        end
      end

      change fn changeset, _context ->
        Ash.Changeset.after_action(changeset, fn _changeset, record ->
          Storage.archive(record)
          {:ok, record}
        end)
      end
    end

    destroy :master_destroy do
      description "Soft deletes media by archiving (master users) - requires nil tenant context"
      multitenancy :bypass
      require_atomic? false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      validate fn changeset, _context ->
        if changeset.data.archived_at do
          {:error,
           field: :archived_at, message: dgettext_noop("errors", "Media is already archived.")}
        else
          :ok
        end
      end

      change fn changeset, _context ->
        Ash.Changeset.set_tenant(changeset, changeset.data.site_id)
      end

      change fn changeset, _context ->
        Ash.Changeset.after_action(changeset, fn _changeset, record ->
          Storage.archive(record)
          {:ok, record}
        end)
      end
    end

    update :unarchive do
      accept []
      require_atomic? false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      change set_attribute(:archived_at, nil)
      atomic_upgrade_with :archived

      change fn changeset, _context ->
        Ash.Changeset.after_action(changeset, fn _changeset, record ->
          Storage.restore(record)
          {:ok, record}
        end)
      end

      description "Restores archived media to active status (tenant users)"
    end

    update :master_unarchive do
      description "Restores archived media to active status (master users) - requires nil tenant context"
      accept []
      multitenancy :bypass
      require_atomic? false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      validate fn changeset, _context ->
        if is_nil(changeset.data.archived_at) do
          {:error,
           field: :archived_at, message: dgettext_noop("errors", "Media is not archived.")}
        else
          :ok
        end
      end

      change set_attribute(:archived_at, nil)

      change fn changeset, _context ->
        Ash.Changeset.after_action(changeset, fn _changeset, record ->
          Storage.restore(record)
          {:ok, record}
        end)
      end

      atomic_upgrade_with :master_archived
    end

    update :toggle_featured do
      description "Toggles the featured status of media (tenant users)"
      accept []
      require_atomic? false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      change fn changeset, _context ->
        current_featured = changeset.data.featured || false
        Ash.Changeset.change_attribute(changeset, :featured, !current_featured)
      end
    end

    update :master_toggle_featured do
      description "Toggles the featured status of media (master users)"
      accept []
      multitenancy :bypass
      require_atomic? false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      change fn changeset, _context ->
        changeset
        |> Ash.Changeset.change_attribute(:featured, !changeset.data.featured)
        |> Ash.Changeset.set_tenant(changeset.data.site_id)
      end
    end

    destroy :permanent_destroy do
      require_atomic? false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      change &Storage.destroy/2

      description "Permanently removes media and version history from database (tenant users) - use with extreme caution"
    end

    destroy :master_permanent_destroy do
      description "Permanently removes media and version history from database (master users) - irreversible and extremely dangerous"
      multitenancy :bypass
      require_atomic? false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      change &Storage.destroy/2
    end

    read :get_with_versions do
      get? true
      description "Gets a single media with paginated sorted versions (tenant users)"

      argument :versions_limit, :integer, allow_nil?: true, default: 20
      argument :versions_offset, :integer, allow_nil?: true, default: 0

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      prepare fn query, context ->
        versions_limit = Ash.Query.get_argument(query, :versions_limit)
        versions_offset = Ash.Query.get_argument(query, :versions_offset)

        Ash.Query.load(query,
          sorted_versions:
            MishkaCmsCore.Runtime.Media.Version
            |> Ash.Query.for_read(:read_any, %{}, actor: context.actor)
            |> Ash.Query.load([:user])
            |> Ash.Query.limit(versions_limit)
            |> Ash.Query.offset(versions_offset)
        )
      end
    end

    read :master_get_with_versions do
      get? true
      multitenancy :bypass
      description "Gets a single media with paginated sorted versions (master users)"

      argument :versions_limit, :integer, allow_nil?: true, default: 20
      argument :versions_offset, :integer, allow_nil?: true, default: 0

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      prepare fn query, context ->
        versions_limit = Ash.Query.get_argument(query, :versions_limit)
        versions_offset = Ash.Query.get_argument(query, :versions_offset)

        Ash.Query.load(query,
          sorted_versions:
            MishkaCmsCore.Runtime.Media.Version
            |> Ash.Query.for_read(:read_any, %{}, actor: context.actor)
            |> Ash.Query.load([:user])
            |> Ash.Query.limit(versions_limit)
            |> Ash.Query.offset(versions_offset)
        )
      end
    end

    read :list_versions do
      pagination offset?: true, default_limit: 20, max_page_size: 100, countable: true
      description "List all versions for a media with pagination (tenant users)"

      argument :media_id, :uuid, allow_nil?: false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      prepare fn query, context ->
        # WHOSE SITE THIS READ READS comes from the actor, not from the tenant alone. No site,
        # no versions.
        acting_site =
          MishkaCmsCore.Runtime.Resources.Preparations.SiteWithGlobals.reading_site(context)

        media_id = Ash.Query.get_argument(query, :media_id)

        case Ash.get(MishkaCmsCore.Runtime.Media, media_id,
               tenant: acting_site,
               authorize?: false
             ) do
          {:ok, _media} ->
            query
            |> Ash.Query.filter(id == ^media_id)
            |> Ash.Query.load(
              sorted_versions:
                MishkaCmsCore.Runtime.Media.Version
                |> Ash.Query.for_read(:read_any)
            )

          {:error, _reason} ->
            Ash.Query.add_error(
              query,
              Ash.Error.Query.NotFound.exception(resource: MishkaCmsCore.Runtime.Media)
            )
        end
      end
    end

    read :master_list_versions do
      multitenancy :bypass
      pagination offset?: true, default_limit: 20, max_page_size: 100, countable: true
      description "List all versions for a media with pagination (master users)"

      argument :media_id, :uuid, allow_nil?: false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      filter expr(id == ^arg(:media_id))

      prepare fn query, _context ->
        Ash.Query.load(query,
          sorted_versions: Ash.Query.for_read(MishkaCmsCore.Runtime.Media.Version, :read_any)
        )
      end
    end

    update :restore_version do
      accept []
      require_atomic? false
      description "Restores the media to a previous version (tenant users)"

      argument :version_id, :uuid, allow_nil?: false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      validate absent(:archived_at) do
        message dgettext_noop(
                  "errors",
                  "Cannot restore version of archived media. Please unarchive it first."
                )
      end

      change {MishkaCmsCore.Runtime.Resources.Changes.RestoreVersion,
              version: MishkaCmsCore.Runtime.Media.Version}

      # A version written before the rule may name another site's category; restoring it does not.
      validate {MishkaCmsCore.Runtime.Resources.Validations.SameSiteReference,
                field: :media_category_id,
                resource: MishkaCmsCore.Runtime.MediaCategory,
                label: dgettext_noop("errors", "folder")}
    end

    action :restore_version_api, :struct do
      description "Restores media content from a specific version in history (tenant users - API)"
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :id, :uuid, allow_nil?: false
      argument :version_id, :uuid, allow_nil?: false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      run {MishkaCmsCore.Runtime.Resources.Actions.RestoreVersion,
           resource: MishkaCmsCore.Runtime.Media,
           version: MishkaCmsCore.Runtime.Media.Version,
           read: :read,
           tenant_read?: true,
           archived:
             dgettext_noop(
               "errors",
               "Cannot restore version of archived media. Please unarchive it first."
             ),
           foreign: dgettext_noop("errors", "Version does not belong to this media.")}
    end

    action :master_restore_version, :struct do
      description "Restores media content from a specific version in history (master users)"
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :id, :uuid, allow_nil?: false
      argument :version_id, :uuid, allow_nil?: false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      run {MishkaCmsCore.Runtime.Resources.Actions.RestoreVersion,
           resource: MishkaCmsCore.Runtime.Media,
           version: MishkaCmsCore.Runtime.Media.Version,
           read: :master_get,
           archived:
             dgettext_noop(
               "errors",
               "Cannot restore version of archived media. Please unarchive it first."
             ),
           foreign: dgettext_noop("errors", "Version does not belong to this media.")}
    end

    action :preview_version, :struct do
      description "Preview a specific version without restoring (tenant users)"
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :media_id, :uuid, allow_nil?: false
      argument :version_id, :uuid, allow_nil?: false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: false}

      run fn input, context ->
        # WHOSE SITE THIS CALL ACTS ON comes from the actor, not from the tenant alone: the reads
        # and the restore below run as the system.
        acting_site =
          MishkaCmsCore.Runtime.Resources.Preparations.SiteWithGlobals.acting_site(context)

        media_id = input.arguments.media_id
        version_id = input.arguments.version_id

        with {:ok, media} when not is_nil(media) <-
               Ash.get(MishkaCmsCore.Runtime.Media, media_id,
                 tenant: acting_site,
                 authorize?: false
               ),
             {:ok, version} when not is_nil(version) <-
               Ash.get(MishkaCmsCore.Runtime.Media.Version, version_id,
                 action: :get_any,
                 authorize?: false
               ),
             :valid <- if(version.version_source_id == media_id, do: :valid, else: :invalid) do
          preview_media =
            MishkaCmsCore.Runtime.Resources.Changes.RestoreVersion.preview(
              media,
              MishkaCmsCore.Runtime.Media,
              version.changes
            )

          {:ok, preview_media}
        else
          :invalid ->
            {:error,
             Ash.Error.Invalid.exception(
               errors: [
                 Ash.Error.Changes.InvalidAttribute.exception(
                   field: :version_id,
                   message: dgettext_noop("errors", "Version does not belong to this media.")
                 )
               ]
             )}

          {:error, _} ->
            {:error, Ash.Error.Query.NotFound.exception(resource: MishkaCmsCore.Runtime.Media)}

          _ ->
            {:error, Ash.Error.Query.NotFound.exception(resource: MishkaCmsCore.Runtime.Media)}
        end
      end
    end

    action :master_preview_version, :struct do
      description "Preview a specific version without restoring (master users)"
      constraints instance_of: MishkaCmsCore.Runtime.Media

      argument :media_id, :uuid, allow_nil?: false
      argument :version_id, :uuid, allow_nil?: false

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      run fn input, _context ->
        media_id = input.arguments.media_id
        version_id = input.arguments.version_id

        with {:ok, media} when not is_nil(media) <-
               Ash.get(MishkaCmsCore.Runtime.Media, media_id,
                 action: :master_get,
                 authorize?: false
               ),
             {:ok, version} when not is_nil(version) <-
               Ash.get(MishkaCmsCore.Runtime.Media.Version, version_id,
                 action: :get_any,
                 authorize?: false
               ),
             :valid <- if(version.version_source_id == media_id, do: :valid, else: :invalid) do
          preview_media =
            MishkaCmsCore.Runtime.Resources.Changes.RestoreVersion.preview(
              media,
              MishkaCmsCore.Runtime.Media,
              version.changes
            )

          {:ok, preview_media}
        else
          :invalid ->
            {:error,
             Ash.Error.Invalid.exception(
               errors: [
                 Ash.Error.Changes.InvalidAttribute.exception(
                   field: :version_id,
                   message: dgettext_noop("errors", "Version does not belong to this media.")
                 )
               ]
             )}

          {:error, _} ->
            {:error, Ash.Error.Query.NotFound.exception(resource: MishkaCmsCore.Runtime.Media)}

          _ ->
            {:error, Ash.Error.Query.NotFound.exception(resource: MishkaCmsCore.Runtime.Media)}
        end
      end
    end
  end

  policies do
    # PREVIEWING A VERSION IS READING IT, though it is a generic action.
    bypass action([:preview_version, :master_preview_version]) do
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions, under: :surface}
    end

    # MEDIA IS CONTENT: anyone under the request's surface reads the library, and writing it takes
    # the media section, `admin:<surface>:runtime:media`.
    policy always() do
      access_type :strict
      authorize_if accessing_from(MishkaCmsCore.Accounts.User, :site)
      authorize_if accessing_from(MishkaCmsCore.Runtime.MediaCategory, :media)

      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: ["admin:dashboard:runtime:media", "admin:api:runtime:media"]}

      forbid_unless action_type(:read)
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions, under: :surface}
    end

    # A RESTORE WRITES THE RECORD, so it is held to the actor at the moment it runs: a master
    # (`site_id` nil) restores any site's record, a site user only its own site's, whatever it holds
    # and whichever tenant it passed. The API and master wrappers restore as the system.
    policy action(:restore_version) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    # WHOSE ROWS A READ SHOWS, held to the actor when it runs, whichever read it is — `:read_any`
    # and `:get_any` included: a master (`site_id` nil) reads any site's rows, a site user its own
    # site's, whatever it holds or passes as a tenant. System reads pass `authorize?: false`.
    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "media"

    publish :create, [[nil, :site_id], "created"]
    publish :form_upload, [[nil, :site_id], "created"]
    publish :update, [[nil, :site_id], "updated"]
    publish :restore_version, [[nil, :site_id], "updated"]
    publish :unarchive, [[nil, :site_id], "updated"]
    publish :toggle_featured, [[nil, :site_id], "updated"]
    publish :destroy, [[nil, :site_id], "destroyed"]
    publish :permanent_destroy, [[nil, :site_id], "destroyed"]

    publish :master_create, [[nil, :site_id], "created"]
    publish :master_form_upload, [[nil, :site_id], "created"]
    publish :master_update, [[nil, :site_id], "updated"]
    publish :master_unarchive, [[nil, :site_id], "updated"]
    publish :master_toggle_featured, [[nil, :site_id], "updated"]
    publish :master_destroy, [[nil, :site_id], "destroyed"]
    publish :master_permanent_destroy, [[nil, :site_id], "destroyed"]
  end

  changes do
    change {Changes.SendToOban, []}, on: [:create, :update, :destroy]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 255, trim?: true
      description "Name of the file"
    end

    attribute :type, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:images, :videos, :audio, :documents]
      description "Type of media (images, videos, audio, documents)"
    end

    attribute :size, :integer do
      allow_nil? false
      public? true
      constraints min: 1
      description "Size of the media file in bytes"
    end

    attribute :format, :string do
      allow_nil? false
      public? true
      constraints trim?: true
      description "Format of the file (e.g., png, pdf, mp4)"
    end

    attribute :featured, :boolean do
      default false
      public? true
      description "Whether the media is featured"
    end

    attribute :dimensions, :map do
      allow_nil? true
      public? true
      default %{}

      constraints fields: [
                    width: [
                      type: :integer,
                      allow_nil?: true
                    ],
                    height: [
                      type: :integer,
                      allow_nil?: true
                    ],
                    unit: [
                      type: :string,
                      allow_nil?: true
                    ],
                    frames: [
                      type: :integer,
                      allow_nil?: true
                    ]
                  ]

      description "Dimensions of the media (width, height, unit, and frames for an animation)"
    end

    attribute :placeholder, :string do
      allow_nil? true
      public? true
      constraints max_length: 16_384, trim?: false, allow_empty?: false
      description "A tiny WebP of the picture as a data: URI, shown behind it while it loads"
    end

    attribute :dominant_color, :string do
      allow_nil? true
      public? true
      constraints match: ~r/\A#[0-9a-f]{6}\z/
      description "The picture's main colour as #rrggbb, for the background of its tile"
    end

    attribute :storage_provider, :string do
      always_select? true
      allow_nil? false
      default "local"
      description "The provider that stored this file, independent of the default for new files"
    end

    attribute :storage_key, :uuid do
      always_select? true
      description "The private version of an object. Local files use their relative path."
    end

    attribute :relative_path, :string do
      allow_nil? false
      public? true
      constraints trim?: true
      description "Relative path to the media file"
    end

    attribute :description, :string do
      allow_nil? true
      public? true
      constraints max_length: 1000, trim?: true
      description "Optional description of the media"
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      read_action :read_any
      allow_nil? false
      public? true
      description "The site this media belongs to"
    end

    belongs_to :media_category, MishkaCmsCore.Runtime.MediaCategory do
      allow_nil? true
      public? true
      description "The category this media belongs to (optional, tenant users)"
    end

    belongs_to :master_media_category, MishkaCmsCore.Runtime.MediaCategory do
      public? true
      source_attribute :media_category_id
      define_attribute? false
      read_action :read_any
      description "The category this media belongs to (master admin access, bypass tenant)"
    end

    has_many :sorted_versions, MishkaCmsCore.Runtime.Media.Version do
      public? true
      source_attribute :id
      destination_attribute :version_source_id
      sort version_inserted_at: :desc
    end
  end

  calculations do
    calculate :version_preview,
              :map,
              {MishkaCmsCore.Runtime.Resources.Calculations.VersionPreview,
               version: MishkaCmsCore.Runtime.Media.Version} do
      public? true
      argument :version_id, :uuid, allow_nil?: false

      description "Retrieves content from one of this record's own versions for preview before restoration"
    end

    calculate :version_count, :integer do
      public? true
      description "Counts total number of versions in media history"

      calculation fn records, _context ->
        Enum.map(records, fn media ->
          case MishkaCmsCore.Runtime.Media.Version
               |> Ash.Query.for_read(:read_any)
               |> Ash.Query.filter(version_source_id == ^media.id)
               |> Ash.count(authorize?: false) do
            {:ok, count} -> count
            _ -> 0
          end
        end)
      end
    end

    calculate :latest_version, :struct do
      public? true
      constraints instance_of: MishkaCmsCore.Runtime.Media.Version
      description "Returns the most recent version for the media"

      calculation fn records, _context ->
        media_ids = Enum.map(records, & &1.id)

        versions_map =
          MishkaCmsCore.Runtime.Media.Version
          |> Ash.Query.for_read(:read_any)
          |> Ash.Query.filter(version_source_id in ^media_ids)
          |> Ash.Query.sort(version_inserted_at: :desc)
          |> Ash.read!(authorize?: false)
          |> Enum.group_by(& &1.version_source_id)
          |> Map.new(fn {k, v} -> {k, List.first(v)} end)

        Enum.map(records, fn media ->
          Map.get(versions_map, media.id)
        end)
      end
    end

    calculate :recent_versions, {:array, :struct} do
      public? true
      constraints items: [instance_of: MishkaCmsCore.Runtime.Media.Version]

      description "Returns the 10 most recent versions for the media in descending order by insertion date"

      calculation fn records, _context ->
        media_ids = Enum.map(records, & &1.id)

        versions_map =
          MishkaCmsCore.Runtime.Media.Version
          |> Ash.Query.for_read(:read_any)
          |> Ash.Query.filter(version_source_id in ^media_ids)
          |> Ash.Query.sort(version_inserted_at: :desc)
          |> Ash.Query.limit(10)
          |> Ash.read!(authorize?: false)
          |> Enum.group_by(& &1.version_source_id)

        Enum.map(records, fn media ->
          Map.get(versions_map, media.id, [])
        end)
      end
    end

    calculate :folder, :map do
      public? true

      calculation fn records, context ->
        MishkaCmsCore.Runtime.Media.folders(records,
          actor: context.actor,
          authorize?: context.authorize?
        )
      end

      description "Returns the folder the file is in as `%{id, name}`, `name` the whole path to it, or nil at the top level"
    end

    calculate :site_folder, :map do
      public? true

      calculation fn records, context ->
        MishkaCmsCore.Runtime.Media.site_folders(records,
          actor: context.actor,
          authorize?: context.authorize?
        )
      end

      description "Returns `folder` with the site's name in front of the path, for a list of every site's files"
    end

    calculate :archived_data_url, :string do
      public? true

      description "Returns the archived picture's small thumbnail as a data: URL, or nil"

      load [
        :archived_at,
        :type,
        :relative_path,
        :site_id,
        :format,
        :storage_provider,
        :storage_key
      ]

      calculation fn records, _context -> Storage.thumbnails(records) end
    end
  end

  identities do
    identity :unique_name_per_site, [:name, :site_id] do
      description "Ensures media names are unique within each site for clear identification"
      message dgettext_noop("errors", "Media name must be unique within a site.")
      all_tenants? true
      nils_distinct? false
    end

    identity :unique_path_per_site, [:relative_path, :site_id] do
      description "Prevents path conflicts by ensuring unique paths per site"
      message dgettext_noop("errors", "Media path must be unique within a site.")
      all_tenants? true
      nils_distinct? false
    end
  end

  @doc """
  Each of `records`' folders as `%{id, name}`, `name` the whole path to it (`photos / 2024`), or
  `nil` for a file at the top level — read once for all of them, as
  `MishkaCmsCore.Runtime.MediaCategory.paths/2` reads, with `opts`' actor.
  """
  @spec folders([map()], keyword()) :: [%{id: Ecto.UUID.t(), name: String.t()} | nil]
  def folders(records, opts) do
    paths =
      records
      |> Enum.map(& &1.media_category_id)
      |> MishkaCmsCore.Runtime.MediaCategory.paths(opts)

    Enum.map(records, fn %{media_category_id: id} ->
      case paths do
        %{^id => path} -> %{id: id, name: path}
        _top_level -> nil
      end
    end)
  end

  @doc """
  Each of `records`' folders as `folders/2` answers them, with the site's name in front of the path
  (`Acme · photos / 2024`), or that name alone at the top level. A gallery card names it where it
  names a folder, so a master on All sites reads whose each file is. The names are those in memory
  (`MishkaCmsCore.Runtime.States.SiteState`), so they cost no query. `folder` is the answer of
  `folders/2` itself.
  """
  @spec site_folders([map()], keyword()) :: [
          %{id: Ecto.UUID.t(), name: String.t(), folder: map() | nil} | nil
        ]
  def site_folders(records, opts) do
    records
    |> folders(opts)
    |> Enum.zip_with(records, &of_site(&1, SiteState.get(&2.site_id)))
  end

  defp of_site(nil, {:ok, site}), do: %{id: site.id, name: site.name, folder: nil}

  defp of_site(folder, {:ok, site}),
    do: %{id: folder.id, name: "#{site.name} · #{folder.name}", folder: folder}

  defp of_site(nil, {:error, :not_found}), do: nil
  defp of_site(folder, {:error, :not_found}), do: Map.put(folder, :folder, folder)

  @doc "The folder a read file is in, without its site's name, whichever of the two calculations was loaded."
  @spec folder_of(map()) :: map() | nil
  def folder_of(%{site_folder: %{folder: folder}}), do: folder
  def folder_of(%{site_folder: nil}), do: nil
  def folder_of(%{folder: folder}), do: folder

  @doc """
  Blocks every libvips loader in this operating-system process but the ones `kind` names:
  `:picture` (JPEG, PNG, WebP, GIF) or `:logo` (those and SVG). The one list every picture reader
  uses; see `MishkaCmsCore.Runtime.Media.Inspect`. The application sets `:picture` in the server
  when it starts, so nothing there can reach another decoder.
  """
  @spec allow_loaders!(MishkaCmsCore.Runtime.Media.Inspect.loaders()) :: :ok
  defdelegate allow_loaders!(kind), to: MishkaCmsCore.Runtime.Media.Inspect

  @allowed_extensions %{
    images: ~w(.jpg .jpeg .png .gif .webp .avif .heic .heif),
    videos: ~w(.mp4 .webm .mov),
    audio: ~w(.mp3 .m4a .wav .ogg),
    documents: ~w(.pdf .doc .docx .xls .xlsx .ppt .pptx .txt .md .markdown .csv .woff2)
  }

  @max_file_size 50_000_000

  @doc """
  The extensions an upload may have, by the type the file is stored as: `.mp3`, `.m4a`, `.wav` and
  `.ogg` are `audio`.
  """
  @spec extensions() :: %{(:images | :videos | :audio | :documents) => [String.t()]}
  def extensions, do: @allowed_extensions

  @doc """
  The `accept` of an `allow_upload/3` that takes files of `type`: its extensions, and the group of
  types (`audio/*`) in place of one the host's `:mime` does not know, as LiveView refuses to start
  with an extension it cannot name a type for. `.m4a` and `.ogg` are two such. The upload's own
  check reads the name and the bytes either way.
  """
  @spec accept(:images | :videos | :audio | :documents) :: [String.t()]
  def accept(type) do
    @allowed_extensions
    |> Map.fetch!(type)
    |> Enum.map(&named_or_group/1)
    |> Enum.uniq()
  end

  defp named_or_group("." <> format = extension) do
    case MIME.has_type?(format) do
      true -> extension
      false -> format |> get_content_type() |> String.replace(~r{/.*}, "/*")
    end
  end

  @doc """
  Checks an uploaded file before it is stored: its extension is one of the allowed ones, it is at most
  50 MB, and its first bytes are the kind the extension names — see
  `MishkaCmsCore.Runtime.FileSignature`. A picture is then opened once, in a peer BEAM
  (`MishkaCmsCore.Runtime.Media.Inspect.read/2` through `MishkaCmsCore.Isolated.run/4`), so the
  server never decodes an upload; one libvips cannot open is refused. A document, a video or
  a recording starts no peer.

  Pass `%{file: file, original_filename: filename}`, and `site_id:` for the site it is stored for.
  Answers `{:ok, info}` with the `name`, `format`, `type`, `size`, `extension` and `source_path` the
  row is made from and `picture`, what the file says about itself (`%{dimensions: ...}`, `%{}` for
  anything but a picture), which `put_picture/2` writes on the row. Else `{:error, error}` naming
  what was wrong with the file.

  ## Telemetry

    * `[:mishka_cms, :media, :inspect, :start | :stop]`, a span around the peer's read of a
      picture; `:stop` metadata has `:site_id`, `:extension` and `:outcome` (`:ok`,
      `:too_many_pixels`, `:not_cleaned`, `:no_decoder`, `:unreadable`)

  A picture is stored with the metadata the site's `media.privacy` setting leaves it
  (`privacy/1`): by default without its GPS position, serial numbers and hidden data.
  """
  @spec validate_and_process_file(%{
          required(:file) => term(),
          required(:original_filename) => String.t(),
          optional(:site_id) => String.t() | nil,
          optional(atom()) => term()
        }) :: {:ok, map()} | {:error, term()}
  def validate_and_process_file(%{file: file, original_filename: filename} = upload) do
    ext = Path.extname(filename) |> String.downcase()
    type = get_media_type(ext)

    with :ok <- validate_extension(ext),
         {:ok, path} <- get_file_path(file),
         {:ok, size} <- get_file_size(path),
         :ok <- validate_file_size(size),
         :ok <- validate_signature(path, ext),
         {:ok, picture} <- inspect_picture(path, type, ext, Map.get(upload, :site_id)),
         ext = Map.get(picture, :converted, ext),
         {:ok, size} <- stored_size(path, ext, size, picture) do
      {:ok,
       %{
         name: upload_name(filename),
         format: String.trim_leading(ext, "."),
         type: type,
         size: size,
         extension: ext,
         source_path: path,
         picture: picture
       }}
    end
  end

  # A picture rewritten without its metadata, or a HEIC rewritten as a JPEG, is a new file: its size
  # is read again, and its first bytes checked again, before the row describes it.
  defp stored_size(path, ext, size, picture) do
    case rewritten?(picture) do
      true ->
        with {:ok, size} <- get_file_size(path),
             :ok <- validate_file_size(size),
             :ok <- validate_signature(path, ext) do
          {:ok, size}
        end

      false ->
        {:ok, size}
    end
  end

  defp rewritten?(%{converted: _extension}), do: true
  defp rewritten?(%{privacy: %{rewritten?: true}}), do: true
  defp rewritten?(_as_uploaded), do: false

  @inspect_event [:mishka_cms, :media, :inspect]

  defp inspect_picture(path, :images, ext, site_id) do
    opts = [max_pixels: max_pixels(), privacy: privacy(site_id), suffix: ext]

    :telemetry.span(@inspect_event, %{site_id: site_id, extension: ext}, fn ->
      result = MishkaCmsCore.Isolated.run(Inspect, :read, [path, opts], nice: 10, timeout: 30_000)
      {answer, outcome} = inspected(result)
      {answer, %{site_id: site_id, extension: ext, outcome: outcome}}
    end)
  end

  defp inspect_picture(_path, _not_a_picture, _ext, _site_id), do: {:ok, %{}}

  defp inspected({:ok, {:ok, picture}}), do: {{:ok, picture}, :ok}

  defp inspected({:ok, {:error, {:too_many_pixels, %{frames: 1} = size}}}) do
    message =
      dgettext_noop(
        "errors",
        "This picture is %{width} x %{height} pixels (%{pixels}). The most a picture may have is %{max} pixels."
      )

    {{:error, file_error(message, pixel_bindings(size))}, :too_many_pixels}
  end

  defp inspected({:ok, {:error, {:too_many_pixels, size}}}) do
    message =
      dgettext_noop(
        "errors",
        "This animation is %{width} x %{height} pixels in %{frames} frames (%{pixels} in all). The most a picture may have is %{max} pixels."
      )

    {{:error, file_error(message, pixel_bindings(size))}, :too_many_pixels}
  end

  defp inspected({:ok, {:error, {:no_decoder, :heic}}}) do
    message =
      dgettext_noop(
        "errors",
        "HEIC photos cannot be read by this site yet. Save the photo as JPEG and upload it again: on an iPhone, Settings, Camera, Formats, Most Compatible."
      )

    {{:error, file_error(message)}, :no_decoder}
  end

  defp inspected({:ok, {:error, {:no_decoder, :avif}}}) do
    message =
      dgettext_noop(
        "errors",
        "AVIF pictures cannot be read by this site yet. Save the picture as JPEG, PNG or WebP and upload it again."
      )

    {{:error, file_error(message)}, :no_decoder}
  end

  defp inspected({:ok, {:error, {:not_cleaned, _kinds}}}) do
    message =
      dgettext_noop(
        "errors",
        "This picture carries its location, camera serial numbers or other hidden data, and they could not be removed, so it was not stored."
      )

    {{:error, file_error(message)}, :not_cleaned}
  end

  defp inspected(_unreadable_or_peer_failed) do
    message = dgettext_noop("errors", "This file is not a picture the site can read.")
    {{:error, file_error(message)}, :unreadable}
  end

  # Numbers, so the message writes them as the reader's language groups digits.
  defp pixel_bindings(%{width: width, height: height, frames: frames, max: max}),
    do: [width: width, height: height, frames: frames, pixels: width * height * frames, max: max]

  @doc """
  The most pixels a picture may have, every frame of an animation counted: the
  `:media_max_pixels` setting of `:mishka_cms_core`, 250 million by default. An upload over it is
  refused (`validate_and_process_file/1`).
  """
  @spec max_pixels() :: pos_integer()
  def max_pixels, do: Application.get_env(:mishka_cms_core, :media_max_pixels, 250_000_000)

  @doc """
  How much metadata the site `site_id` removes from an uploaded picture: its `media.privacy`
  setting, `"remove_sensitive"`, `"strip_all"` or `"keep"` (see
  `MishkaCmsCore.Runtime.Media.Inspect`). Read from the settings cache, no query.
  """
  @spec privacy(String.t() | nil) :: String.t()
  def privacy(site_id) do
    case MishkaCmsCore.Settings.get("media.privacy", "remove_sensitive", site_id) do
      mode when mode in ["remove_sensitive", "strip_all", "keep"] -> mode
      _unknown -> "remove_sensitive"
    end
  end

  @picture_attributes [dimensions: %{}, placeholder: nil, dominant_color: nil]

  @doc """
  Writes what `validate_and_process_file/1` measured on a picture (its `:picture`) onto the row
  `changeset` makes: its `dimensions`, `placeholder` and `dominant_color`, each empty when the
  picture did not give it (a document gives none). Only ever from the server: the actions take it
  as the private argument `picture`, so a form or a JSON:API request cannot set it.
  """
  @spec put_picture(Ash.Changeset.t(), map() | nil) :: Ash.Changeset.t()
  def put_picture(changeset, picture) when is_map(picture) do
    @picture_attributes
    |> Enum.reduce(changeset, fn {attribute, empty}, changeset ->
      Ash.Changeset.force_change_attribute(
        changeset,
        attribute,
        Map.get(picture, attribute, empty)
      )
    end)
    |> put_privacy(Map.get(picture, :privacy))
    |> queue_variants(picture)
  end

  def put_picture(changeset, nil), do: put_picture(changeset, %{})

  # A measured picture gets its variants made (`Media.Derivatives`), queued in the same transaction.
  defp queue_variants(changeset, %{dimensions: %{width: _}}) do
    Ash.Changeset.after_action(changeset, fn _changeset, media ->
      with :ok <-
             MishkaCmsCore.Runtime.Media.Derivatives.enqueue(media.site_id, media.relative_path),
           do: {:ok, media}
    end)
  end

  defp queue_variants(changeset, _not_a_picture), do: changeset

  defp put_privacy(changeset, nil), do: changeset

  defp put_privacy(changeset, privacy) do
    Ash.Changeset.after_action(changeset, fn _changeset, media ->
      {:ok, Ash.Resource.put_metadata(media, :privacy, privacy)}
    end)
  end

  @privacy_kinds [:location, :device_id, :tracking_id, :hidden_data, :person]

  @doc """
  One sentence for the editor about what the picture `media` just stored gave away, or `nil` when
  there is nothing to say: what was removed from it, or, when its site keeps metadata, what it
  still carries. Read from the `:privacy` metadata the upload put on the record it returned, which
  is never stored; a record read back later has none and says nothing.

  It never calls a picture clean: the scan does not read a camera maker's own notes.
  """
  @spec privacy_notice(struct()) :: String.t() | nil
  def privacy_notice(%{__metadata__: %{privacy: privacy}}), do: notice(privacy)
  def privacy_notice(_media), do: nil

  defp notice(%{mode: "strip_all", rewritten?: true}),
    do: dgettext("errors", "All metadata was removed from this picture before it was stored.")

  defp notice(%{mode: "keep", found: found}) do
    case phrases(found) do
      nil ->
        nil

      list ->
        dgettext(
          "errors",
          "This picture still carries %{list}. Anyone who downloads it can read them.",
          list: list
        )
    end
  end

  defp notice(%{removed: removed}) do
    case phrases(removed) do
      nil ->
        nil

      list ->
        dgettext("errors", "Removed from this picture before it was stored: %{list}.", list: list)
    end
  end

  defp phrases(kinds) do
    case Enum.filter(@privacy_kinds, &(&1 in kinds)) do
      [] -> nil
      shown -> Enum.map_join(shown, ", ", &kind_phrase/1)
    end
  end

  defp kind_phrase(:location), do: dgettext("errors", "the place it was taken")
  defp kind_phrase(:device_id), do: dgettext("errors", "the camera's serial numbers")
  defp kind_phrase(:tracking_id), do: dgettext("errors", "tracking identifiers")

  defp kind_phrase(:hidden_data),
    do: dgettext("errors", "hidden data such as a small copy of the uncropped picture")

  defp kind_phrase(:person), do: dgettext("errors", "the name of a person")

  defp validate_extension(ext) do
    all_extensions =
      @allowed_extensions
      |> Map.values()
      |> List.flatten()

    if ext in all_extensions do
      :ok
    else
      {:error,
       Ash.Error.Invalid.exception(
         errors: [
           Ash.Error.Changes.InvalidAttribute.exception(
             field: :file,
             message:
               dgettext_noop(
                 "errors",
                 "File type %{extension} is not allowed. Allowed: %{allowed}."
               ),
             vars: [extension: ext, allowed: Enum.join(all_extensions, ", ")]
           )
         ]
       )}
    end
  end

  # THE FIRST BYTES, NOT THE NAME. An extension is whatever the uploader typed, and the file is
  # served from the site's own origin, so a page or a script saved as `cover.png` would run for
  # whoever opened its address. `MishkaCmsCore.Runtime.FileSignature` reads what the file is.
  defp validate_signature(path, ext) do
    case FileSignature.matches?(path, ext) do
      true ->
        :ok

      false ->
        {:error,
         Ash.Error.Invalid.exception(
           errors: [
             Ash.Error.Changes.InvalidAttribute.exception(
               field: :file,
               message:
                 dgettext_noop(
                   "errors",
                   "The content of this file is not a %{extension} file."
                 ),
               vars: [extension: ext]
             )
           ]
         )}
    end
  end

  defp validate_file_size(size) when size > @max_file_size do
    max_mb = div(@max_file_size, 1_000_000)

    {:error,
     Ash.Error.Invalid.exception(
       errors: [
         Ash.Error.Changes.InvalidAttribute.exception(
           field: :file,
           message: dgettext_noop("errors", "File size exceeds the maximum of %{max} MB."),
           vars: [max: max_mb]
         )
       ]
     )}
  end

  defp validate_file_size(0) do
    {:error,
     Ash.Error.Invalid.exception(
       errors: [
         Ash.Error.Changes.InvalidAttribute.exception(
           field: :file,
           message: dgettext_noop("errors", "This file is empty.")
         )
       ]
     )}
  end

  defp validate_file_size(_size), do: :ok

  defp get_file_path(file) do
    case Ash.Type.File.path(file) do
      {:ok, path} -> {:ok, path}
      {:error, :not_supported} -> {:error, dgettext_noop("errors", "File source not supported")}
    end
  end

  defp get_file_size(path) do
    case File.stat(path) do
      {:ok, %{size: size}} ->
        {:ok, size}

      {:error, reason} ->
        {:error,
         file_error(dgettext_noop("errors", "Cannot read file: %{reason}"),
           reason: inspect(reason)
         )}
    end
  end

  defp get_media_type(ext) do
    cond do
      ext in @allowed_extensions.images -> :images
      ext in @allowed_extensions.videos -> :videos
      ext in @allowed_extensions.audio -> :audio
      ext in @allowed_extensions.documents -> :documents
      true -> :documents
    end
  end

  @doc """
  The `name` an upload of `filename` carries into the create: the `Changes.InternalName` slug of its
  basename without the extension, at most 200 characters, so it is lowercase `a-z`, `0-9` and single
  inner `-`. `form_upload` sets the name in a `before_action`, after `Changes.InternalName` has run,
  so this function, not that change, is what makes the stored name a slug there.

  A filename with no Latin letter or digit left (`صورة.jpg`) never fails the upload: it gets a
  generated name, `media-` and eight random hex characters, so two such files do not collide on
  `unique_name_per_site`. A name with a Latin part keeps it (`photo صورة.jpg` is `photo`). This is
  the one place that rule lives; names typed by an admin keep `Changes.InternalName`'s refusal.

  Public because that name is the row's own key — `unique_name_per_site` — so anything asking whether
  a file is already in a site's library has to ask under the name an upload of it would produce.
  `MishkaCmsCore.Dev.SeedMedia` is the caller: working the rule out a second time over there would
  be a second answer that could disagree with this one.
  """
  @spec upload_name(String.t()) :: String.t()
  def upload_name(filename) when is_binary(filename) do
    filename
    |> Path.basename(Path.extname(filename))
    |> MishkaSlug.slugify([max_length: 200] ++ Changes.InternalName.options())
    |> case do
      {:ok, name} ->
        name

      {:error, _nothing_latin} ->
        "media-" <> Base.encode16(:crypto.strong_rand_bytes(4), case: :lower)
    end
  end

  @doc """
  The event fired after an update stores a new file for a media row:
  `"cms_core:media:after_replace"`. A rename fires only the action's own `after_update`.

  A name function, not a name built at run time, so `MishkaInstaller.Event.Discovery` finds the
  event and a plugin or a trigger list can offer it.
  """
  @spec replace_event() :: String.t()
  def replace_event, do: "cms_core:media:after_replace"

  @doc """
  The event fired after a job deleted the stored objects of a media version:
  `"cms_core:media:after_purge"`. A name function for the same reason as `replace_event/0`.
  """
  @spec purge_event() :: String.t()
  def purge_event, do: "cms_core:media:after_purge"

  # EVERY MEDIA FILE LIVES IN ITS SITE'S OWN FOLDER, `uploads/<site_id>/media/`, and moves to
  # `uploads_archived/<site_id>/media/` while its row is archived. `relative_path` is the file's URL,
  # `/uploads/<site_id>/media/<category>/<file>`, which the endpoint serves while the site is up.
  # `:media_static_dir` points the folder both sit in elsewhere, as tests do.
  @doc """
  The host's static folder, which `/uploads` and the other public files are served from: the
  `:media_static_dir` setting of `:mishka_cms_core`, `priv/static` by default.
  """
  @spec static_dir() :: Path.t()
  def static_dir, do: Application.get_env(:mishka_cms_core, :media_static_dir, "priv/static")

  defp media_folder(tree, site_id), do: Path.join([static_dir(), tree, site_id, "media"])

  @doc """
  Where the media file `relative_path` of the site `site_id` is on disk: `:active` under `uploads/`,
  `:archived` under `uploads_archived/`, and `:relative`, its URL with any `.` and `..` worked out.

  `:error` unless it is a file inside that site's own media folder, `/uploads/<site_id>/media/`: a
  path naming another site, another folder of the same site, or climbing out with `..` or through a
  symbolic link is refused, and so is one naming a folder — live or archived — rather than a file,
  which a move or a rename would carry off whole, with every other row's file in it. Every function
  here that writes, reads, moves or deletes a media file asks this first, with the row's own
  `site_id`, and touches nothing when it is refused.
  """
  @spec storage_paths(term(), term()) ::
          {:ok, %{relative: String.t(), active: Path.t(), archived: Path.t()}} | :error
  def storage_paths("/uploads/" <> relative, site_id) when is_binary(site_id) do
    own = media_folder("uploads", site_id)

    with {:ok, ^site_id} <- Ecto.UUID.cast(site_id),
         [^site_id, "media" | [_ | _] = inner] <- Path.split(relative),
         {:ok, clean} when clean != "" <- Path.safe_relative(Path.join(inner), own),
         active = Path.join(own, clean),
         archived = Path.join(media_folder("uploads_archived", site_id), clean),
         false <- File.dir?(active) or File.dir?(archived) do
      {:ok,
       %{
         relative: Path.join(["/uploads", site_id, "media", clean]),
         active: active,
         archived: archived
       }}
    else
      _outside -> :error
    end
  end

  def storage_paths(_relative_path, _site_id), do: :error

  # THE ONE GATE IN FRONT OF THE DISK. A refused path is announced on `cms_core:media:path_refused`
  # as `%{op:, relative_path:, site_id:}` — `op` one of `:save`, `:replace`, `:archive`,
  # `:unarchive`, `:delete`, `:read`, or `:source` for an upload's own file (`staged_upload/2`) —
  # for a plugin to log or alert on; the file it names is left where it is.
  @doc false
  def own_file(op, relative_path, site_id) do
    case storage_paths(relative_path, site_id) do
      {:ok, paths} -> {:ok, paths}
      :error -> refuse_path(op, relative_path, site_id)
    end
  end

  defp refuse_path(op, path, site_id) do
    MishkaInstaller.Event.Hook.call(
      "cms_core:media:path_refused",
      %{op: op, relative_path: path, site_id: site_id},
      return: false
    )

    :error
  end

  @doc """
  The file a form's upload entry names in its `path`, when it is one a form's upload was staged as.

  MishkaGervaz consumes each upload of a submitted form into `System.tmp_dir!()` as
  `gervaz_<n>_<client name>` and hands the action that path in `media_files`
  (`MishkaGervaz.Form.Web.Events.SubmitHandler`). But `media_files` is a map a request can carry
  too — as a form field, or as a JSON:API attribute — and the file it names is copied into the
  site's folder and then deleted. So only a regular file straight inside that folder and named that
  way is taken, `..` worked out first; a symbolic link, a folder, and every other path answer
  `:error`, are announced on `cms_core:media:path_refused` as op `:source` with the row's
  `site_id`, and are left untouched.
  """
  @spec staged_upload(term(), term()) :: {:ok, Path.t()} | :error
  def staged_upload(path, site_id) when is_binary(path) do
    staged = Path.expand(path)

    with true <- Path.dirname(staged) == Path.expand(System.tmp_dir!()),
         "gervaz_" <> _ <- Path.basename(staged),
         {:ok, %File.Stat{type: :regular}} <- File.lstat(staged) do
      {:ok, staged}
    else
      _not_staged -> refuse_path(:source, path, site_id)
    end
  end

  def staged_upload(path, site_id), do: refuse_path(:source, path, site_id)

  # An upload's file is stored before its row is written, so a refused row takes its file with it.
  defp keep_file_if_created({:ok, _media} = created, _stored), do: created

  defp keep_file_if_created({:error, _refused} = refused, stored) do
    Storage.discard(stored)
    refused
  end

  @doc "Stores an upload and returns the server-owned file attributes for the new row."
  def store_upload(info, site_id, category_id) do
    case Storage.save(info, site_id, category_id) do
      {:ok, _file} = saved ->
        saved

      {:error, {:unconfirmed, file}} ->
        Storage.discard(file)
        store_error()

      {:error, _reason} ->
        store_error()
    end
  end

  defp store_error,
    do: {:error, file_error(dgettext_noop("errors", "Could not store the uploaded file."))}

  @doc """
  Puts the upload `file_info` in place of the file `existing_relative_path` names, at the same path,
  or beside it under the new extension when the format changed. The old file's variants are
  removed at once, so the old picture is never shown again.

  `{:error, :not_own_file}` when that path is not a file of the site `site_id`'s own folder — see
  `storage_paths/2` — and nothing is written: the caller stores the upload as a new file instead.
  """
  def replace_file_in_storage(file_info, existing_relative_path, site_id) do
    with {:ok, old} <- own_file(:replace, existing_relative_path, site_id),
         {:ok, new} <- own_file(:replace, replaced_path(old.relative, file_info), site_id),
         {:ok, _relative} = replaced <- replace_file(file_info.source_path, old, new) do
      :ok = Derivatives.remove(site_id, old.relative)
      replaced
    else
      :error -> {:error, :not_own_file}
      {:error, _reason} = failed -> failed
    end
  end

  @doc false
  def replaced_path(relative_path, %{extension: new_ext}) do
    old_ext = Path.extname(relative_path)

    if String.downcase(old_ext) == String.downcase(new_ext),
      do: relative_path,
      else: String.replace_suffix(relative_path, old_ext, new_ext)
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp replace_file(source_path, old, new) do
    same_format? = old.active == new.active
    backup_path = old.active <> ".replacing"

    with :ok <- backup_old_file(old.active, backup_path),
         :ok <- File.cp(source_path, new.active) do
      File.rm(backup_path)
      File.rm(source_path)
      if !same_format?, do: File.rm(old.active)
      {:ok, new.relative}
    else
      {:error, reason} ->
        restore_backup(old.active, backup_path)
        if !same_format?, do: File.rm(new.active)

        {:error,
         file_error(dgettext_noop("errors", "Failed to replace file: %{reason}"),
           reason: inspect(reason)
         )}
    end
  end

  defp file_error(message, bindings \\ []) do
    message = Gettext.dgettext(MishkaCmsCore.Gettext, "errors", message, bindings)

    Ash.Error.Invalid.exception(
      errors: [Ash.Error.Changes.InvalidAttribute.exception(field: :file, message: message)]
    )
  end

  defp backup_old_file(full_path, backup_path) do
    if File.exists?(full_path) do
      File.rename(full_path, backup_path)
    else
      :ok
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp restore_backup(full_path, backup_path) do
    if File.exists?(backup_path) do
      File.rm(full_path)
      File.rename(backup_path, full_path)
    end
  end

  @doc """
  Removes a media file for good, live or archived, with its variants — a file of the site
  `site_id`'s own folder only (see `storage_paths/2`). Any other path answers `{:error, :not_own_file}` and is left alone.
  """
  # sobelow_skip ["Traversal.FileModule"]
  # Every path is one `own_file/3` built inside the site's own folder.
  def delete_file_from_storage(relative_path, site_id) do
    case own_file(:delete, relative_path, site_id) do
      {:ok, %{relative: relative, active: active, archived: archived}} ->
        :ok = Derivatives.remove(site_id, relative)

        cond do
          File.exists?(active) ->
            remove_file(active, media_folder("uploads", site_id))

          File.exists?(archived) ->
            File.rm(archived_thumbnail(archived))
            remove_file(archived, media_folder("uploads_archived", site_id))

          true ->
            :ok
        end

      :error ->
        {:error, :not_own_file}
    end
  end

  @doc """
  Moves an archived row's file into `uploads_archived/`, where the endpoint does not serve it, and
  removes its variants (`MishkaCmsCore.Runtime.Media.Derivatives`) — a file
  of the site `site_id`'s own folder only (see `storage_paths/2`). Any other path answers
  `{:error, :not_own_file}` and is left alone.
  """
  def archive_file(relative_path, site_id) do
    case own_file(:archive, relative_path, site_id) do
      {:ok, %{relative: relative, active: active, archived: archived}} ->
        with :ok <- move_file(active, archived, media_folder("uploads", site_id)) do
          keep_archived_thumbnail(site_id, relative, archived)
          Derivatives.remove(site_id, relative)
        end

      :error ->
        {:error, :not_own_file}
    end
  end

  @doc """
  Moves a restored row's file back to `uploads/` and queues its variants; the counterpart of
  `archive_file/2`.
  """
  # sobelow_skip ["Traversal.FileModule"]
  # Every path is one `own_file/3` built inside the site's own folder.
  def unarchive_file(relative_path, site_id) do
    case own_file(:unarchive, relative_path, site_id) do
      {:ok, %{relative: relative, active: active, archived: archived}} ->
        File.rm(archived_thumbnail(archived))

        with :ok <- move_file(archived, active, media_folder("uploads_archived", site_id)),
             do: Derivatives.enqueue(site_id, relative)

      :error ->
        {:error, :not_own_file}
    end
  end

  @doc """
  An archived picture's thumbnail as a `data:` URL, the only way the admin can still show it:
  `uploads_archived/` is not served. The thumbnail is the picture's `thumb` variant
  (`MishkaCmsCore.Runtime.Media.Derivatives`, 320 px, a few KB), kept beside the archived file when
  it was archived, never the file itself. `nil` when there is none (a picture archived before its
  variants were made, or not a picture), or the path is not a file of the site `site_id`'s own
  folder (see `storage_paths/2`).
  """
  # sobelow_skip ["Traversal.FileModule"]
  def get_archived_image_data_uri(relative_path, site_id, _format) do
    with {:ok, %{archived: archived}} <- own_file(:read, relative_path, site_id),
         {:ok, binary} <- File.read(archived_thumbnail(archived)) do
      "data:image/webp;base64," <> Base.encode64(binary)
    else
      _none -> nil
    end
  end

  defp archived_thumbnail(archived), do: archived <> ".thumb.webp"

  # The `thumb` variant, copied before the variants go, so an archived picture can still be shown.
  # sobelow_skip ["Traversal.FileModule"]
  defp keep_archived_thumbnail(site_id, relative, archived) do
    with {:ok, spec} <- Derivatives.spec(:thumb),
         {:ok, dir} <- Derivatives.dir(site_id, relative),
         thumb = Derivatives.file(dir, {:thumb, spec}),
         true <- File.regular?(thumb) do
      File.cp(thumb, archived_thumbnail(archived))
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp remove_file(path, folder) do
    File.rm(path)
    cleanup_empty_dirs(Path.dirname(path), folder)
    :ok
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp move_file(source, dest, source_folder) do
    with true <- File.exists?(source),
         :ok <- File.mkdir_p(Path.dirname(dest)),
         :ok <- rename_or_copy(source, dest) do
      cleanup_empty_dirs(Path.dirname(source), source_folder)
      :ok
    else
      false -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # A rename cannot cross disks, so two trees on different ones take a copy and a delete.
  # sobelow_skip ["Traversal.FileModule"]
  defp rename_or_copy(source, dest) do
    case File.rename(source, dest) do
      :ok -> :ok
      {:error, _reason} -> with :ok <- File.cp(source, dest), do: File.rm(source)
    end
  end

  # Up from a file removed or moved away, each folder it leaves empty goes too — up to, never
  # including, the site's own media folder.
  defp cleanup_empty_dirs(dir, folder) do
    if String.starts_with?(dir, folder <> "/") and File.ls(dir) == {:ok, []} do
      File.rmdir(dir)
      cleanup_empty_dirs(Path.dirname(dir), folder)
    end
  end

  # Only these formats are named; anything else is served as a download.
  @content_types %{
    "jpg" => "image/jpeg",
    "jpeg" => "image/jpeg",
    "png" => "image/png",
    "gif" => "image/gif",
    "webp" => "image/webp",
    "avif" => "image/avif",
    "svg" => "image/svg+xml",
    "mp4" => "video/mp4",
    "webm" => "video/webm",
    "mov" => "video/quicktime",
    "mp3" => "audio/mpeg",
    "m4a" => "audio/mp4",
    "wav" => "audio/wav",
    "ogg" => "audio/ogg",
    "pdf" => "application/pdf",
    "doc" => "application/msword",
    "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    "xls" => "application/vnd.ms-excel",
    "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "ppt" => "application/vnd.ms-powerpoint",
    "pptx" => "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    "txt" => "text/plain",
    "md" => "text/markdown",
    "markdown" => "text/markdown",
    "csv" => "text/csv",
    "woff2" => "font/woff2"
  }

  def get_content_type(format),
    do: Map.get(@content_types, String.downcase(format), "application/octet-stream")

  @doc """
  The type the file at `path` is stored and served with: this library's own for a format it takes,
  else the one `:mime` knows. `:mime` alone would serve `.m4a` and `.ogg` as a download.
  """
  @spec content_type(String.t()) :: String.t()
  def content_type(path) do
    format = path |> Path.extname() |> String.trim_leading(".") |> String.downcase()
    Map.get_lazy(@content_types, format, fn -> MIME.from_path(path) end)
  end
end
