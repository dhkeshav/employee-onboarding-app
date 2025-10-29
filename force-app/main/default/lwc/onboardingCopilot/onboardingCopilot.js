import { LightningElement, track } from 'lwc';
import copilotStatic from '@salesforce/resourceUrl/AiImage';
import getSuggestions from '@salesforce/apex/OnboardingCopilotService.getSuggestions';
import sendManagerReminders from '@salesforce/apex/OnboardingCopilotService.sendManagerReminders';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

export default class OnboardingCopilot extends LightningElement {
    // expose static resource to template
    copilotImg = copilotStatic;

    @track suggestions = [];
    @track loading = true;
    lastRefresh;

    connectedCallback() {
        this.loadSuggestions();
    }

    // map severity -> CSS class
    _bubbleClassForSeverity(sev) {
        switch (sev) {
            case 'Critical': return 'bubble bot critical';
            case 'Warning': return 'bubble bot warning';
            default: return 'bubble bot info';
        }
    }

    // map actionType -> label
    _actionLabelForType(actionType) {
        if (actionType === 'sendReminder') return 'Send Reminders';
        if (actionType === 'scheduleReview') return 'Schedule Review';
        return 'Take Action';
    }

    // prepare suggestions for template (precompute fields)
    _prepareSuggestions(raw) {
        if (!raw) return [];
        return raw.map(s => {
            const actionType = s.actionType || 'none';
            const hasAction = actionType && actionType !== 'none';
            return {
                id: s.id,
                message: s.message,
                severity: s.severity,
                actionType: actionType,
                relatedEmployeeIds: s.relatedEmployeeIds || [],
                bubbleClass: this._bubbleClassForSeverity(s.severity),
                hasAction: hasAction,
                actionLabel: hasAction ? this._actionLabelForType(actionType) : ''
            };
        });
    }

    async loadSuggestions() {
        this.loading = true;
        this.suggestions = [];
        try {
            const data = await getSuggestions();
            this.suggestions = this._prepareSuggestions(data);
            this.lastRefresh = new Date().toLocaleString();
        } catch (error) {
            this.showToast('Error', error?.body?.message || 'Failed to load insights', 'error');
        } finally {
            // Keep typing animation visible briefly
            setTimeout(() => { this.loading = false; }, 400);
        }
    }

    async handleAction(event) {
        const sugId = event.currentTarget.dataset.id;
        const suggestion = this.suggestions.find(x => x.id === sugId);
        if (!suggestion) return;

        if (suggestion.actionType === 'sendReminder') {
            await this._sendReminders(suggestion);
        } else if (suggestion.actionType === 'scheduleReview') {
            this.showToast('Manager Review', 'Review task triggered for flagged employees.', 'info');
            this.dispatchEvent(new CustomEvent('copilotaction', { detail: { type: 'scheduleReview', suggestionId: suggestion.id } }));
        }
    }

    async _sendReminders(suggestion) {
        try {
            this.loading = true;
            const sent = await sendManagerReminders({ employeeIds: suggestion.relatedEmployeeIds });
            this.showToast('Success', `${sent} reminder email(s) sent successfully.`, 'success');
            this.dispatchEvent(new CustomEvent('copilotaction', { detail: { type: 'reminderSent', suggestionId: suggestion.id } }));
            await this.loadSuggestions();
        } catch (error) {
            this.showToast('Error', error?.body?.message || 'Failed to send reminders', 'error');
        } finally {
            this.loading = false;
        }
    }

    handleIgnore(event) {
        const sugId = event.currentTarget.dataset.id;
        this.suggestions = this.suggestions.filter(s => s.id !== sugId);
        this.showToast('Ignored', 'Suggestion removed from list.', 'info');
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}