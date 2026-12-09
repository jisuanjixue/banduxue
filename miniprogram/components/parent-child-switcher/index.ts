import { ParentStudentItem } from "../../types/family";

Component({
  properties: {
    students: {
      type: Array,
      value: [] as ParentStudentItem[]
    },
    selectedStudentId: {
      type: Number,
      value: 0
    }
  },

  data: {
    selectedStudent: null as ParentStudentItem | null
  },

  observers: {
    "students, selectedStudentId": function (students: ParentStudentItem[], selectedId: number) {
      const found = (students || []).find((s) => s.id === selectedId) || null;
      this.setData({ selectedStudent: found });
    }
  },

  methods: {
    onSelectStudent(event: WechatMiniprogram.TouchEvent) {
      const id = Number(event.currentTarget.dataset.id || 0);
      if (!id || id === this.data.selectedStudentId) {
        return;
      }
      this.triggerEvent("select", { studentId: id });
    }
  }
});
