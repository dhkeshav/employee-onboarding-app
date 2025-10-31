import { LightningElement, track } from 'lwc';
import copilotStatic from '@salesforce/resourceUrl/AiImage';
import getSuggestions from '@salesforce/apex/OnboardingCopilotService.getSuggestions';
import getManagerEmails from '@salesforce/apex/OnboardingCopilotService.getManagerEmails';
import sendManagerReminders from '@salesforce/apex/OnboardingCopilotService.sendManagerReminders';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

export default class OnboardingCopilot extends LightningElement {
    copilotImg = copilotStatic;
    @track suggestions = [];
    @track loading = true;
    @track lastRefresh;
    @track showRecipientModal = false;
    @track recipientEmails = '';
    pendingEmployeeIdsForSend = [];

    connectedCallback() {
        this.loadSuggestions();
    }

    // Load suggestions from Apex
    async loadSuggestions() {
        this.loading = true;
        try {
            const data = await getSuggestions();
            this.suggestions = this.prepareSuggestions(data);
            this.lastRefresh = new Date().toLocaleTimeString();
        } catch (err) {
            this.showToast('Error', err?.body?.message || 'Failed to load suggestions', 'error');
        } finally {
            this.loading = false;
        }
    }

    // Prepare suggestions for UI
    prepareSuggestions(data) {
        if (!data) return [];
        return data.map(s => ({
            ...s,
            bubbleClass: this.getBubbleClass(s.severity),
            hasAction: s.actionType !== 'none',
            actionLabel: s.actionType === 'sendReminder' ? 'Send Reminder' :
                         s.actionType === 'scheduleReview' ? 'Schedule Review' : ''
        }));
    }

    // Define bubble color based on severity
    getBubbleClass(severity) {
        switch (severity) {
            case 'Critical': return 'bubble bot critical';
            case 'Warning': return 'bubble bot warning';
            default: return 'bubble bot info';
        }
    }

    // Handle ignoring a suggestion
    handleIgnore(event) {
        const id = event.currentTarget.dataset.id;
        this.suggestions = this.suggestions.filter(s => s.id !== id);
        this.showToast('Info', 'Suggestion ignored.', 'info');
    }

    // Handle main action (send reminder / schedule review)
    async handleAction(event) {
        const id = event.currentTarget.dataset.id;
        const suggestion = this.suggestions.find(s => s.id === id);
        if (!suggestion) return;

        if (suggestion.actionType === 'sendReminder') {
            await this.openRecipientModal(suggestion);
        } else if (suggestion.actionType === 'scheduleReview') {
            this.showToast('Info', 'Manager review task will be scheduled (feature placeholder).', 'info');
        }
    }

    // Open modal and prefill manager emails
    async openRecipientModal(suggestion) {
        if (!suggestion.relatedEmployeeIds || suggestion.relatedEmployeeIds.length === 0) {
            this.showToast('Error', 'No related employees found.', 'error');
            return;
        }
        this.pendingEmployeeIdsForSend = suggestion.relatedEmployeeIds;
        try {
            const emails = await getManagerEmails({ employeeIds: this.pendingEmployeeIdsForSend });
            this.recipientEmails = (emails || []).join(', ');
            this.showRecipientModal = true;
        } catch (err) {
            this.showToast('Error', err?.body?.message || 'Failed to fetch emails', 'error');
        }
    }

    // Close modal
    closeRecipientModal() {
        this.showRecipientModal = false;
        this.recipientEmails = '';
        this.pendingEmployeeIdsForSend = [];
    }

    // Update textarea input
    handleRecipientChange(event) {
        this.recipientEmails = event.target.value;
    }

    // Confirm and send reminder emails
    async confirmSendReminders() {
        const emailList = (this.recipientEmails || '')
            .split(',')
            .map(e => e.trim())
            .filter(e => e.length > 0);

        if (emailList.length === 0) {
            this.showToast('Error', 'Enter at least one email address.', 'error');
            return;
        }

        try {
            this.loading = true;
            const result = await sendManagerReminders({
                employeeIds: this.pendingEmployeeIdsForSend,
                overrideEmails: emailList
            });
            this.showToast('Success', `${result} reminder email(s) sent successfully.`, 'success');
            this.closeRecipientModal();
            await this.loadSuggestions();
        } catch (err) {
            this.showToast('Error', err?.body?.message || 'Failed to send reminders', 'error');
        } finally {
            this.loading = false;
        }
    }

    // Toast utility
    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
