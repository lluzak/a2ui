# The Basic Catalog drawn with daisyUI classes instead of the gem's defaults.
#
# How an application puts agent-drawn surfaces into its own design system:
# subclass the component, emit the markup the system wants, and map the
# component name to the subclass. config/application.rb installs this set as
# the default for every renderer.
module DaisyUi
  Default = A2ui::Renderer::Html::Components::Default

  class Button < Default::Button
    VARIANTS = { "primary" => "btn-primary", "secondary" => "btn-secondary", "text" => "btn-ghost" }.freeze

    def render
      tag.button(child_html, type: html.interactive? ? "submit" : "button", disabled: !valid?,
        **base_attributes(class: "btn #{VARIANTS.fetch(property('variant').to_s, 'btn-neutral')}")
          .deep_merge(action_attributes))
    end
  end

  class Text < Default::Text
    SIZES = {
      "h1" => [ :h1, "text-3xl font-semibold" ], "h2" => [ :h2, "text-2xl font-semibold" ],
      "h3" => [ :h3, "text-xl font-semibold" ], "h4" => [ :h4, "text-lg font-medium" ],
      "h5" => [ :h5, "font-medium" ], "caption" => [ :p, "text-sm opacity-60" ]
    }.freeze

    def render
      element, classes = SIZES.fetch(property("variant").to_s, [ :p, "" ])
      tag.public_send(element, text_property("text"), **base_attributes(class: classes))
    end
  end

  class TextField < Default::TextField
    def render
      tag.fieldset(legend_html + input_html + error_html, **base_attributes(class: "fieldset"))
    end

    private

    def legend_html
      label = text_property("label")
      label.empty? ? "".html_safe : tag.legend(label, class: "fieldset-legend")
    end

    def error_html
      valid? ? "".html_safe : tag.p(validation_errors.join(" "), class: "label text-error")
    end

    def input_html
      if property("variant").to_s == "longText"
        return tag.textarea(text_property("value"), name: field_name, class: "textarea w-full", rows: 3)
      end

      tag.input(name: field_name, value: text_property("value"), type: input_type,
        class: "input w-full", placeholder: text_property("placeholder").presence)
    end

    def input_type
      { "number" => "number", "obscured" => "password" }.fetch(property("variant").to_s, "text")
    end
  end

  class DateTimeInput < TextField
    private

    def input_type
      property("enableTime") ? "datetime-local" : "date"
    end
  end

  class Slider < TextField
    private

    def input_html
      tag.input(type: "range", name: field_name, value: text_property("value"),
        min: property("min") || 0, max: property("max") || 100, class: "range range-primary w-full")
    end
  end

  class CheckBox < Default::CheckBox
    def render
      tag.label(
        tag.input(type: "checkbox", name: field_name, value: "true",
          checked: property("value") == true, class: "checkbox") + tag.span(text_property("label")),
        **base_attributes(class: "label cursor-pointer justify-start gap-3")
      )
    end
  end

  class ChoicePicker < Default::ChoicePicker
    def render
      tag.fieldset(legend_html + safe_join(options),
        **base_attributes(class: "fieldset border border-base-300 rounded-box p-4"))
    end

    private

    def legend_html
      label = text_property("label")
      label.empty? ? "".html_safe : tag.legend(label, class: "fieldset-legend")
    end

    def multiple?
      property("variant").to_s == "multipleSelection"
    end

    def selected
      Array(property("value")).map { |value| A2ui::Renderer::Coercion.to_text(value) }
    end

    def options
      name = multiple? && field_name ? "#{field_name}[]" : field_name

      Array(property("options")).filter_map do |option|
        next unless option.is_a?(Hash)

        tag.label(
          tag.input(type: multiple? ? "checkbox" : "radio", name: name, value: option["value"],
            checked: selected.include?(option["value"]), class: multiple? ? "checkbox" : "radio") +
            tag.span(A2ui::Renderer::Coercion.to_text(option["label"])),
          class: "label cursor-pointer justify-start gap-3"
        )
      end
    end
  end

  class Card < Default::Card
    def render
      tag.div(tag.div(child_html, class: "card-body"),
        **base_attributes(class: "card bg-base-100 border border-base-300"))
    end
  end

  class Divider < Default::Divider
    def render
      tag.div("", **base_attributes(class: "divider"))
    end
  end

  # The Basic Catalog, ours where we have one.
  COMPONENTS = Default::COMPONENTS.merge(
    "Button" => Button, "Text" => Text, "TextField" => TextField, "DateTimeInput" => DateTimeInput,
    "Slider" => Slider, "CheckBox" => CheckBox, "ChoicePicker" => ChoicePicker,
    "Card" => Card, "Divider" => Divider
  ).freeze
end
