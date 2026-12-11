// assets/js/chat-hooks.js
// Chat interface hooks for Phoenix LiveView

export const ChatHooks = {
  ScrollToBottom: {
    mounted() {
      this.scrollToBottom();

      // Auto-scroll when new messages arrive
      this.handleEvent("scroll-to-bottom", () => {
        this.scrollToBottom();
      });
    },
    updated() {
      this.scrollToBottom();
    },
    scrollToBottom() {
      this.el.scrollTop = this.el.scrollHeight;
    },
  },

  MessageInput: {
    mounted() {
      // Focus input on mount
      if (this.el && typeof this.el.focus === "function") this.el.focus();

      // Keep reference so we can remove it on destroy
      this._onKeydown = (e) => {
        // Ctrl+Enter reserved for potential multiline in the future
        if (e.ctrlKey && e.key === "Enter") {
          e.preventDefault();
        }

        // Tab completion for nicknames/commands
        if (e.key === "Tab") {
          e.preventDefault();
          this.handleTabCompletion();
        }

        // Command history
        if (e.key === "ArrowUp") {
          e.preventDefault();
          this.pushEvent("history-up");
        }
        if (e.key === "ArrowDown") {
          e.preventDefault();
          this.pushEvent("history-down");
        }
      };
      this.el.addEventListener("keydown", this._onKeydown);
    },
    destroyed() {
      if (this._onKeydown) this.el.removeEventListener("keydown", this._onKeydown);
    },

    handleTabCompletion() {
      const input = this.el;
      const value = input.value;
      const cursorPos = input.selectionStart;

      const beforeCursor = value.slice(0, cursorPos);
      const afterCursor = value.slice(cursorPos);

      const match = beforeCursor.match(/(\S+)$/);
      if (!match) return;

      const partial = match[1];

      // Command completion
      if (partial.startsWith("/")) {
        this.completeCommand(partial, beforeCursor, afterCursor, input);
      } else {
        // Nickname completion via server
        this.completeNickname(partial, beforeCursor, afterCursor, input);
      }
    },

    completeCommand(partial, before, after, input) {
      const commands = ["/help", "/join", "/nick", "/me", "/agents", "/clear"];
      const matches = commands.filter((cmd) => cmd.startsWith(partial));

      if (matches.length === 1) {
        const completed = matches[0];
        const newBefore = before.replace(/\S+$/, completed + " ");
        input.value = newBefore + after;
        input.selectionStart = input.selectionEnd = newBefore.length;
      } else if (matches.length > 1) {
        this.pushEvent("show-completions", { completions: matches });
      }
    },

    completeNickname(partial, _before, _after, _input) {
      // Ask LiveView for nickname completion
      this.pushEvent("complete-nickname", { partial });
    },
  },

  ChannelList: {
    mounted() {
      this._onKeydown = (e) => {
        if (e.key === "Enter" || e.key === " ") {
          e.preventDefault();
          e.target.click();
        }
      };
      this.el.addEventListener("keydown", this._onKeydown);
    },
    destroyed() {
      if (this._onKeydown) this.el.removeEventListener("keydown", this._onKeydown);
    },
  },

  NotificationHandler: {
    mounted() {
      if ("Notification" in window && Notification.permission === "default") {
        Notification.requestPermission();
      }
    },
    showNotification(title, options = {}) {
      if ("Notification" in window && Notification.permission === "granted") {
        const notification = new Notification(title, {
          icon: "/favicon.ico",
          badge: "/favicon.ico",
          tag: "prismatic-chat",
          ...options,
        });
        setTimeout(() => notification.close(), 5000);
        return notification;
      }
    },
  },

  AutofocusHook: {
    mounted() {
      if (this.el && typeof this.el.focus === "function") this.el.focus();
    },
    updated() {
      if (this.el && typeof this.el.focus === "function") this.el.focus();
    },
  },
};

// Optional default export if you prefer: export default ChatHooks
