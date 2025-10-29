public with sharing class OnboardingCopilotService {
    // DTO for suggestions shown in LWC
    public class Suggestion {
        @AuraEnabled public String id;
        @AuraEnabled public String message;
        @AuraEnabled public String severity; // Info / Warning / Critical
        @AuraEnabled public String actionType; // sendReminder / scheduleReview / none
        @AuraEnabled public List<Id> relatedEmployeeIds;
        public Suggestion(String id, String message, String severity, String actionType, List<Id> relatedEmployeeIds) {
            this.id = id;
            this.message = message;
            this.severity = severity;
            this.actionType = actionType;
            this.relatedEmployeeIds = relatedEmployeeIds;
        }
    }

    /**
     * Returns a list of "AI-like" onboarding suggestions
     * Used by the Copilot LWC
     */
    @AuraEnabled(cacheable=true)
    public static List<Suggestion> getSuggestions() {
        List<Suggestion> out = new List<Suggestion>();

        // 1️⃣ Overdue Document tasks
        List<Onboarding_Task__c> overdueDocs = [
            SELECT Id, Employee__c
            FROM Onboarding_Task__c
            WHERE Task_Type__c = 'Document'
            AND Status__c != 'Completed'
            AND Due_Date__c < :Date.today()
            ORDER BY Due_Date__c ASC
            LIMIT 10
        ];
        if (!overdueDocs.isEmpty()) {
            Set<Id> empIds = new Set<Id>();
            for (Onboarding_Task__c t : overdueDocs) empIds.add(t.Employee__c);
            out.add(new Suggestion(
                'overdue_docs',
                empIds.size() + ' employees have overdue document submissions. Send reminders to managers?',
                'Critical',
                'sendReminder',
                new List<Id>(empIds)
            ));
        }

        // 2️⃣ Flagged background checks
        List<Employee__c> flagged = [
            SELECT Id
            FROM Employee__c
            WHERE Background_Check_Status__c = 'Flagged'
            LIMIT 10
        ];
        if (!flagged.isEmpty()) {
            List<Id> fIds = new List<Id>();
            for (Employee__c e : flagged) fIds.add(e.Id);
            out.add(new Suggestion(
                'flagged_bg',
                fIds.size() + ' background checks are flagged. Schedule manager review?',
                'Warning',
                'scheduleReview',
                fIds
            ));
        }

        // 3️⃣ Low progress employees (<50% completion)
        Map<Id, List<Onboarding_Task__c>> taskMap = new Map<Id, List<Onboarding_Task__c>>();
        for (Onboarding_Task__c t : [
            SELECT Id, Employee__c, Status__c
            FROM Onboarding_Task__c
            WHERE Employee__c != null
        ]) {
            if (!taskMap.containsKey(t.Employee__c))
                taskMap.put(t.Employee__c, new List<Onboarding_Task__c>());
            taskMap.get(t.Employee__c).add(t);
        }

        List<Id> lowIds = new List<Id>();
        for (Id eId : taskMap.keySet()) {
            List<Onboarding_Task__c> tasks = taskMap.get(eId);
            if (tasks.isEmpty()) continue;

            Integer total = tasks.size();
            Integer completed = 0;
            for (Onboarding_Task__c t : tasks) {
                if (t.Status__c == 'Completed') completed++;
            }

            Decimal pct = (Decimal.valueOf(completed) / Decimal.valueOf(total)) * 100;
            if (pct < 50) lowIds.add(eId);
        }

        if (!lowIds.isEmpty()) {
            // Limit safely without subList error
            List<Id> limitedIds = new List<Id>();
            Integer count = Math.min(5, lowIds.size());
            for (Integer i = 0; i < count; i++) {
                limitedIds.add(lowIds[i]);
            }

            out.add(new Suggestion(
                'low_progress',
                lowIds.size() + ' employees have low onboarding progress (<50%). Recommend sending nudges.',
                'Warning',
                'sendReminder',
                limitedIds
            ));
        }

        // 4️⃣ Positive insight - recently completed employees
        AggregateResult[] recentCompleted = [
            SELECT COUNT(Id) cnt
            FROM Employee__c
            WHERE Onboarding_Status__c = 'Completed'
            AND LastModifiedDate = LAST_N_DAYS:7
        ];
        if (!recentCompleted.isEmpty()) {
            Integer cnt = (Integer) recentCompleted[0].get('cnt');
            if (cnt > 0) {
                out.add(new Suggestion(
                    'celebrate',
                    cnt + ' employees successfully onboarded this week 🎉 Great job HR!',
                    'Info',
                    'none',
                    new List<Id>()
                ));
            }
        }

        // Default fallback
        if (out.isEmpty()) {
            out.add(new Suggestion(
                'all_ok',
                'All onboarding tasks are on track 👍',
                'Info',
                'none',
                new List<Id>()
            ));
        }

        return out;
    }

    /**
     * Sends reminder emails to managers for given employees.
     * Returns number of emails sent.
     */
    @AuraEnabled
    public static Integer sendManagerReminders(List<Id> employeeIds) {
        if (employeeIds == null || employeeIds.isEmpty()) return 0;

        Map<Id, Employee__c> empMap = new Map<Id, Employee__c>(
            [SELECT Id, Name, Manager__c, Manager__r.Email, Start_Date__c
             FROM Employee__c
             WHERE Id IN :employeeIds]
        );

        Map<String, List<Employee__c>> byManager = new Map<String, List<Employee__c>>();
        for (Employee__c e : empMap.values()) {
            if (e.Manager__r != null && e.Manager__r.Email != null) {
                String mgrEmail = e.Manager__r.Email;
                if (!byManager.containsKey(mgrEmail))
                    byManager.put(mgrEmail, new List<Employee__c>());
                byManager.get(mgrEmail).add(e);
            }
        }

        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
        for (String managerEmail : byManager.keySet()) {
            List<Employee__c> emps = byManager.get(managerEmail);

            String subject = 'Reminder: Pending Onboarding Items for Your Team';
            String body = 'Hello,\n\nThe following employees have pending onboarding items:\n\n';
            for (Employee__c e : emps) {
                body += '- ' + e.Name +
                    (e.Start_Date__c != null ? ' (Start Date: ' + e.Start_Date__c + ')' : '') + '\n';
            }
            body += '\nPlease follow up to ensure onboarding is completed on time.\n\nRegards,\nOnboarding Copilot';

            Messaging.SingleEmailMessage msg = new Messaging.SingleEmailMessage();
            msg.setToAddresses(new String[]{ managerEmail });
            msg.setSubject(subject);
            msg.setPlainTextBody(body);
            emails.add(msg);
        }

        if (!emails.isEmpty()) {
            try {
                Messaging.sendEmail(emails);
                return emails.size();
            } catch (Exception ex) {
                System.debug('Error sending emails: ' + ex.getMessage());
                return 0;
            }
        }
        return 0;
    }
}