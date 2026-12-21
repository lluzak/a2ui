# frozen_string_literal: true

module A2ui
  module Renderer
    class Html
      module Components
        # The Basic Catalog, drawn as HTML - what Html.default_components holds
        # until an application sets its own.
        #
        # Markup is semantic and lightly styled: layout the protocol specifies
        # (direction, justification, alignment, weight) is inline because it is
        # part of the payload, and the rest is left to CSS through `a2ui-` class
        # names. To change one, subclass it and map the name to your class.
        module Default
          # Text, with a variant that chooses the element.
          #
          # The reference renderers pass text through a Markdown pass. This does
          # not: rendering model-authored Markdown means either shipping a
          # Markdown dependency or hand-rolling a sanitiser, and getting that
          # wrong turns a generated surface into an injection. Text is escaped.
          class Text < Component
            ELEMENTS = {
              "h1" => :h1, "h2" => :h2, "h3" => :h3, "h4" => :h4, "h5" => :h5,
              "caption" => :small, "body" => :p
            }.freeze

            def render
              element = ELEMENTS.fetch(property("variant").to_s, :p)

              tag.send(element, text_property("text"), **base_attributes)
            end
          end

          class Image < Component
            FIT = {
              "contain" => "contain", "cover" => "cover", "fill" => "fill",
              "none" => "none", "scaleDown" => "scale-down"
            }.freeze

            def render
              tag.img(**base_attributes(
                src: UrlPolicy.media(text_property("url")),
                alt: text_property("description"),
                loading: "lazy",
                style: object_fit
              ))
            end

            private

            def object_fit
              fit = FIT[property("fit").to_s]
              fit && "object-fit: #{fit};"
            end
          end

          # An icon is a name from the client's own icon set, so the name is
          # rendered as data and left for CSS or a host override to draw.
          class Icon < Component
            def render
              tag.span("", **base_attributes(
                role: "img",
                aria: { label: text_property("name") },
                data: { a2ui_icon: text_property("name") }
              ))
            end
          end

          class Video < Component
            def render
              tag.video(**base_attributes(
                src: UrlPolicy.media(text_property("url")), poster: UrlPolicy.media(text_property("posterUrl")), controls: true
              ))
            end
          end

          class AudioPlayer < Component
            def render
              tag.audio(**base_attributes(
                src: UrlPolicy.media(text_property("url")), controls: true, aria: { label: text_property("description") }
              ))
            end
          end

          # Row, Column and List differ only in axis and defaults.
          class Flex < Component
            def render
              tag.div(children_html, **base_attributes(style: flex_style))
            end

            private

            def direction
              "row"
            end

            def flex_style
              [
                "display: flex;",
                "flex-direction: #{direction};",
                "justify-content: #{JUSTIFY.fetch(property('justify').to_s, 'flex-start')};",
                "align-items: #{ALIGN.fetch(property('align').to_s, 'stretch')};"
              ].join(" ")
            end
          end

          class Row < Flex; end

          class Column < Flex
            private

            def direction
              "column"
            end
          end

          class List < Flex
            def render
              tag.ul(items, **base_attributes(style: flex_style))
            end

            private

            def items
              safe_join(children.map { |child| tag.li(html.render_child(child, depth)) })
            end

            def direction
              property("direction").to_s == "horizontal" ? "row" : "column"
            end
          end

          class Card < Component
            def render
              tag.div(child_html, **base_attributes)
            end
          end

          # Tabs render as a list of panels with their titles. Which panel is
          # showing is client-side state a server-rendered surface does not
          # have, so all of them are drawn and the host may hide the rest.
          class Tabs < Component
            def render
              tag.div(safe_join(panels), **base_attributes)
            end

            private

            def panels
              Array(property("tabs")).each_with_index.map do |tab, index|
                next unless tab.is_a?(Hash)

                tag.section(
                  tag.h3(Coercion.to_text(tab["title"]), class: "a2ui-tab-title") +
                    html.render_component(tab["child"], context, depth + 1),
                  class: "a2ui-tab",
                  data: { a2ui_tab: index }
                )
              end.compact
            end
          end

          # A modal is drawn as a details/summary pair: the trigger opens it
          # without any script, which is as close as server-rendered HTML gets
          # to the client-side original.
          class Modal < Component
            def render
              tag.details(
                tag.summary(html.render_component(property("trigger"), context, depth + 1)) +
                  tag.div(html.render_component(property("content"), context, depth + 1), class: "a2ui-modal-content"),
                **base_attributes
              )
            end
          end

          class Divider < Component
            def render
              vertical = property("axis").to_s == "vertical"

              tag.hr(**base_attributes(
                aria: { orientation: vertical ? "vertical" : "horizontal" },
                style: vertical ? "border-left-width: 1px; align-self: stretch;" : nil
              ))
            end
          end

          class Button < Component
            def render
              return link if open_url

              tag.button(
                child_html,
                **base_attributes(
                  type: html.interactive? ? "submit" : "button",
                  disabled: !valid?,
                  class: "a2ui-button-#{property('variant') || 'default'}"
                ).deep_merge(action_attributes)
              )
            end

            private

            # An openUrl action is resolved at bind time to the checked URL. A
            # link opens it on the user's own click, which is the activation
            # the function requires, and needs no script.
            def link
              tag.a(
                child_html,
                **base_attributes(
                  href: open_url,
                  target: "_blank",
                  rel: "noopener noreferrer",
                  class: "a2ui-button-#{property('variant') || 'default'}"
                )
              )
            end

            def open_url
              action = property("action")
              action["openUrl"] if action.is_a?(Hash)
            end
          end

          # Inputs carry the data path they are bound to as their field name, so
          # a submission can be written straight back into the data model.
          class Field < Component
            def render
              tag.label(label_html + input_html + validation_html.to_s.html_safe, **base_attributes)
            end

            private

            def label_html
              label = text_property("label")
              label.empty? ? "".html_safe : tag.span(label, class: "a2ui-label")
            end

            def input_html
              tag.input(**input_attributes)
            end

            def input_attributes
              { name: field_name, value: text_property("value"), class: "a2ui-input" }.compact
            end
          end

          class TextField < Field
            TYPES = { "number" => "number", "obscured" => "password", "shortText" => "text" }.freeze

            private

            def input_html
              return tag.textarea(text_property("value"), **text_area_attributes) if long_text?

              super
            end

            def long_text?
              property("variant").to_s == "longText"
            end

            def text_area_attributes
              { name: field_name, class: "a2ui-input" }.compact
            end

            def input_attributes
              super.merge(
                type: TYPES.fetch(property("variant").to_s, "text"),
                pattern: property("validationRegexp")
              ).compact
            end
          end

          class CheckBox < Field
            private

            def input_attributes
              {
                type: "checkbox",
                name: field_name,
                value: "true",
                checked: Coercion.to_boolean(property("value")),
                class: "a2ui-input"
              }.compact
            end
          end

          class Slider < Field
            private

            def input_attributes
              super.merge(
                type: "range",
                min: property("min"),
                max: property("max")
              ).compact
            end
          end

          class DateTimeInput < Field
            # What each input type accepts as a value. An agent writes RFC 3339,
            # seconds and offset included, and a browser shows that as empty.
            WIRE = {
              "datetime-local" => /\A\d{4}-\d\d-\d\dT\d\d:\d\d/,
              "date" => /\A\d{4}-\d\d-\d\d/,
              "time" => /(?<=T|\A)\d\d:\d\d/
            }.freeze

            private

            # ponytail: keeps the clock time as written and drops the offset;
            # convert to the user's zone if a surface ever spans zones.
            def input_attributes
              super.merge(type: input_type, value: wire(text_property("value")),
                min: wire(property("min")), max: wire(property("max"))).compact
            end

            def wire(value)
              value.to_s[WIRE.fetch(input_type)]
            end

            # The protocol lets a payload ask for a date, a time, or both.
            def input_type
              date = property("enableDate") != false
              time = property("enableTime") == true

              return "datetime-local" if date && time
              return "time" if time

              "date"
            end
          end

          class ChoicePicker < Component
            def render
              tag.fieldset(legend + safe_join(options) + validation_html.to_s.html_safe, **base_attributes)
            end

            private

            def legend
              label = text_property("label")
              label.empty? ? "".html_safe : tag.legend(label)
            end

            def options
              Array(property("options")).filter_map do |option|
                next unless option.is_a?(Hash)

                tag.label(option_input(option) + tag.span(Coercion.to_text(option["label"])), class: "a2ui-option")
              end
            end

            def option_input(option)
              tag.input(
                type: multiple? ? "checkbox" : "radio",
                name: options_field_name,
                value: option["value"],
                checked: selected.include?(option["value"]),
                class: "a2ui-input"
              )
            end

            def multiple?
              property("variant").to_s == "multipleSelection"
            end

            # A multi-select posts several values under one name, which Rails
            # collects into an array when the name ends in [].
            def options_field_name
              name = field_name
              return nil if name.nil?

              multiple? ? "#{name}[]" : name
            end

            def selected
              Array(property("value")).map { |value| Coercion.to_text(value) }
            end
          end

          # The Basic Catalog's components, by the name a payload uses.
          COMPONENTS = {
            "Text" => Text, "Image" => Image, "Icon" => Icon, "Video" => Video, "AudioPlayer" => AudioPlayer,
            "Row" => Row, "Column" => Column, "List" => List, "Card" => Card, "Tabs" => Tabs, "Modal" => Modal,
            "Divider" => Divider, "Button" => Button, "TextField" => TextField, "CheckBox" => CheckBox,
            "ChoicePicker" => ChoicePicker, "Slider" => Slider, "DateTimeInput" => DateTimeInput
          }.freeze
        end
      end
    end
  end
end
