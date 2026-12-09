import { IconName } from "../../types/session";
import { buildSvgDataUri } from "../../utils/icons";

Component({
  properties: {
    name: {
      type: String,
      value: "bookOpen"
    },
    color: {
      type: String,
      value: "#146C54"
    },
    size: {
      type: Number,
      value: 36
    }
  },

  data: {
    dataUri: ""
  },

  observers: {
    "name, color": function (name: string, color: string) {
      this.setData({
        dataUri: buildSvgDataUri(name as IconName, color || "#146C54")
      });
    }
  },

  lifetimes: {
    attached() {
      this.setData({
        dataUri: buildSvgDataUri(this.data.name as IconName, this.data.color || "#146C54")
      });
    }
  }
});
