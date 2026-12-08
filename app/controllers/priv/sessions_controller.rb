# frozen_string_literal: true

module Priv
  class SessionsController < Api::V1::BaseController
    before_action :scope_to_current_account!
    before_action :authenticate_with_token!
    before_action :set_resource, only: %i[show destroy]

    def index
      sessions = apply_pagination(authorized_scope(apply_scopes(current_account.sessions.active)).preload(:account, :bearer))
      authorize! sessions

      render jsonapi: sessions
    end

    def show
      authorize! resource

      render jsonapi: resource
    end

    def destroy
      authorize! resource

      # expire current session cookies if we're revoking the current session
      if resource == current_session
        unset_session_cookies(resource)
      end

      resource.destroy
    end

    private

    # NB: not named session because that would shadow the controller's session
    attr_reader :resource

    def set_resource
      scoped_sessions = authorized_scope(current_account.sessions.active)

      # sessions use an encrypted http-only cookie so a client such as Portal can't
      # know the ID of its own session, hence the alias
      session_id = if params[:id] == 'current'
                     current_session&.id
                   else
                     params[:id]
                   end

      raise Keygen::Error::NotFoundError.new(model: Session.name, id: params[:id]) if
        session_id.nil?

      @resource = scoped_sessions.find(session_id)

      Current.resource = resource
    end
  end
end
