{
  pkgs,
  ...
}:
let
  inherit (pkgs.home-assistant-custom-lovelace-modules)
    auto-entities
    bubble-card
    clock-weather-card
    decluttering-card
    hourly-weather
    mini-graph-card
    mini-media-player
    mushroom
    plotly-chart-card
    universal-remote-card
    vacuum-card
    versatile-thermostat-ui-card
    weather-chart-card
    ;
in
{
  services.home-assistant = rec {
    customComponents = [
      pkgs.home-assistant-custom-components.uix
    ];

    customLovelaceModules = [
      auto-entities
      bubble-card
      clock-weather-card
      decluttering-card
      hourly-weather
      mini-graph-card
      mini-media-player
      mushroom
      plotly-chart-card
      universal-remote-card
      vacuum-card
      versatile-thermostat-ui-card
      weather-chart-card
    ];

    config = {
      frontend = {
        themes = "!include_dir_merge_named themes/";
      };

      template = [
        {
          trigger = [
            {
              trigger = "event";
              event_type = "bubble_card_update_modules";
            }
          ];

          sensor = [
            {
              name = "Bubble Card Modules";
              state = "saved";
              icon = "mdi:puzzle";
              attributes = {
                modules = "{{ trigger.event.data.modules }}";
                last_updated = "{{ trigger.event.data.last_updated }}";
              };
            }

            {
              name = "Lights on count";
              unique_id = "lights_on_count";
              default_entity_id = "sensor.lights_on_count";
              state = ''
                {% set lights_on = states.light
                  | selectattr("state", "eq", "on")
                  | list
                  | count %}
                {{ lights_on }}
              '';
            }

            {
              name = "Window open count";
              unique_id = "window_open_count";
              state = ''
                {% set windows_on = states.binary_sensor
                  | selectattr("attributes.device_class", "eq", "window")
                  | selectattr("state", "eq", "on")
                  | list
                  | count %}
                {{ windows_on }}
              '';
            }

            {
              name = "Media Player Active";
              unique_id = "media_player_active";
              state = ''
                {% set media_players_active = states.media_player
                  | selectattr("state", "in", ["playing", "paused"])
                  | list
                  | count %}
                {{ media_players_active > 0 }}
              '';
              icon = ''
                {% if states.media_player
                  | selectattr("state", "in", ["playing", "paused"])
                  | list
                  | count > 0 %}
                  mdi:cast-connected
                {% else %}
                  mdi:cast-off
                {% endif %}
              '';
            }
            {
              name = "Battery Level Attention";
              unique_id = "battery_level_attention";
              state = ''
                {% set low_battery_devices = states.sensor
                  | selectattr("attributes.device_class", "eq", "battery")
                  | map(attribute="state")
                  | map('int')
                  | select("lt", 20)
                  | list
                  | count %}
                {{ low_battery_devices > 0 }}
              '';
              icon = ''
                {% if states.sensor
                  | selectattr("attributes.device_class", "eq", "battery")
                  | map(attribute="state")
                  | map('int')
                  | select("lt", 20)
                  | list
                  | count > 0 %}
                  mdi:battery-alert
                {% else %}
                  mdi:battery
                {% endif %}
              '';
            }
            rec {
              name = "Battery Health Attention";
              unique_id = "battery_health_attention";
              state = ''
                {% set bad_health_devices = states.sensor
                  | selectattr("entity_id", "search", "battery_health")
                  | selectattr("entity_id", "ne", "sensor.${unique_id}")
                  | selectattr("state", "ne", "good")
                  | list
                  | count %}
                {{ bad_health_devices > 0 }}
              '';
              icon = ''
                {% if states.sensor
                  | selectattr("entity_id", "search", "battery_health")
                  | selectattr("entity_id", "ne", "sensor.${unique_id}")
                  | selectattr("state", "ne", "good")
                  | list
                  | count > 0 %}
                  mdi:battery-alert
                {% else %}
                  mdi:battery
                {% endif %}
              '';
            }
          ];
        }
      ];

      lovelace = {
        resource_mode = "yaml";
        resources = [
          {
            url = "/local/nixos-lovelace-modules/bubble-pop-up-fix.js";
            type = "module";
          }
        ]
        ++ (
          # These are installed via HACS normally, but we need to include them here to actually activate them.
          [
            "button-card/button-card.js"
            "config-template-card/config-template-card.js"
            "custom-brand-icons/custom-brand-icons.js"
            "ha-floorplan/floorplan.js"
            "hass-selfhst-icons/hass-selfhst-icons.js"
            "Home-Assistant-Lovelace-Local-Conditional-card/local-conditional-card.js"
            "lovelace-hass-arlo/hass-arlo.js"
            "lovelace-layout-card/layout-card.js"
            "lovelace-navbar-card/navbar-card.js"
            "my-cards/my-cards.js"
            "stack-in-card/stack-in-card.js"
            "swipe-card/swipe-card.js"
            "vertical-stack-in-card/vertical-stack-in-card.js"
            "weather-card/weather-card.js"
          ]
          |> map (resource: {
            type = "module";
            url = "/local/community/${resource}";
          })
        )
        ++ (map (card: {
          url = "/local/nixos-lovelace-modules/${card.entrypoint or (card.pname + ".js")}?${card.version}";
          type = "module";
        }) customLovelaceModules);
      };
    };
  };
}
