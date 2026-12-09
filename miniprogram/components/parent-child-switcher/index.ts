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
    },
    selectedStudent: {
      type: Object,
      value: {} as Partial<ParentStudentItem>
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
