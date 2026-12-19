# What the user does on a surface the agent drew.
#
# The submission carries the field values and the control that fired. Writing
# the fields back first matters: the action's context is resolved against the
# data model, so the agent should see what the user typed, not what it last set.
class ActionsController < ApplicationController
  def create
    surface = conversation.surface(params.require(:surface))
    surface.apply_fields(unwrap(:fields))
    component_id, action_name = unwrap(:trigger).first

    event = surface.action_event(component_id: component_id, action_name: action_name)
    conversation.ask(client_event(surface, event).to_prompt, role: "event")

    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.replace("conversation", partial: "chats/conversation",
        locals: { conversation: conversation }) }
      format.html { redirect_to chat_path }
    end
  rescue A2ui::Error => e
    conversation.note(e.message)

    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.replace("conversation", partial: "chats/conversation",
        locals: { conversation: conversation }) }
      format.html { redirect_to chat_path }
    end
  end

  private

  def client_event(surface, event)
    A2ui::ClientEvent::Parser
      .new(version: surface.catalog.version, catalog: surface.catalog)
      .parse(event)
  end

  # Params arrive as ActionController::Parameters; the renderer wants plain
  # hashes keyed by the JSON pointers it rendered.
  def unwrap(key)
    params.fetch(key, {}).permit!.to_h
  end
end
