Component({
  properties: {
    card: {
      type: Object,
      value: undefined
    }
  },

  data: {
    // 0: default folded; 1: first tap requested confirm; 2: confirmed revealed
    answerRevealStep: 0
  },

  observers: {
    "card.id"() {
      // Always reset to default folded state when switching mistakes or children.
      this.setData({ answerRevealStep: 0 });
    }
  },

  methods: {
    onRequestRevealAnswer() {
      this.setData({ answerRevealStep: 1 });
    },

    onConfirmRevealAnswer() {
      this.setData({ answerRevealStep: 2 });
    },

    onFoldAnswer() {
      this.setData({ answerRevealStep: 0 });
    }
  }
});
