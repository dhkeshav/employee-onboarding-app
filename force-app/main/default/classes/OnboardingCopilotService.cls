public with sharing class OnboardingCopilotService {

    public class Suggestion {
        @AuraEnabled public String id;
        @AuraEnabled public String message;
        @AuraEnabled public String severity;
        @AuraEnabled public String actionType;
        @AuraEnabled public List<Id> relatedEmployeeIds;
        public Suggestion() { relatedEmployeeIds = new List<Id>(); }
    }

    // ---------------------------
    // MAIN AI INSIGHTS
    // ---------------------------
    @AuraEnabled(cacheable=true)
    public static List<Suggestion> getSuggestions() {
        List<Suggestion> out = new List<Suggestion>();

        // 1️⃣ Overdue Document tasks
        List<Onboarding_Task__c> overdueTasks = [
            SELECT Id, Employee__c
            FROM Onboarding_Task__c
            WHERE Task_Type__c = 'Document'
              AND Status__c != 'Completed'
              AND Due_Date__c < :Date.today()
            LIMIT 50
        ];
        if (!overdueTasks.isEmpty()) {
            Set<Id> empIds = new Set<Id>();
            for (Onboarding_Task__c t : overdueTasks) if (t.Employee__c != null) empIds.add(t.Employee__c);
            Suggestion s = new Suggestion();
            s.id = 'overdue-' + String.valueOf(Datetime.now().getTime());
            s.message = empIds.size() + ' employees have overdue document submissions. Send reminders?';
            s.severity = 'Critical';
            s.actionType = 'sendReminder';
            s.relatedEmployeeIds = new List<Id>(empIds);
            out.add(s);
        }

        // 2️⃣ Flagged background checks
        List<Employee__c> flaggedEmps = [
            SELECT Id FROM Employee__c WHERE Background_Check_Status__c = 'Flagged' LIMIT 50
        ];
        if (!flaggedEmps.isEmpty()) {
            Suggestion s2 = new Suggestion();
            s2.id = 'flagged-' + String.valueOf(Datetime.now().getTime());
            s2.message = flaggedEmps.size() + ' background checks are flagged. Schedule manager review?';
            s2.severity = 'Warning';
            s2.actionType = 'scheduleReview';
            for (Employee__c e : flaggedEmps) s2.relatedEmployeeIds.add(e.Id);
            out.add(s2);
        }

        // 3️⃣ Low progress employees
        List<Onboarding_Task__c> allTasks = [
            SELECT Id, Employee__c, Status__c
            FROM Onboarding_Task__c
            WHERE Employee__c != null
        ];
        Map<Id, List<Onboarding_Task__c>> taskMap = new Map<Id, List<Onboarding_Task__c>>();
        for (Onboarding_Task__c t : allTasks) {
            if (!taskMap.containsKey(t.Employee__c)) taskMap.put(t.Employee__c, new List<Onboarding_Task__c>());
            taskMap.get(t.Employee__c).add(t);
        }

        List<Id> lowProgressEmpIds = new List<Id>();
        for (Id empId : taskMap.keySet()) {
            List<Onboarding_Task__c> tasks = taskMap.get(empId);
            Integer total = tasks.size(), completed = 0;
            for (Onboarding_Task__c t : tasks) if (t.Status__c == 'Completed') completed++;
            if (total > 0 && (Decimal.valueOf(completed) / total) < 0.5) lowProgressEmpIds.add(empId);
        }

        if (!lowProgressEmpIds.isEmpty()) {
            Suggestion s3 = new Suggestion();
            s3.id = 'lowprogress-' + String.valueOf(Datetime.now().getTime());
            s3.message = lowProgressEmpIds.size() + ' employees have low onboarding progress. Send reminders?';
            s3.severity = 'Warning';
            s3.actionType = 'sendReminder';
            s3.relatedEmployeeIds = lowProgressEmpIds;
            out.add(s3);
        }

        // ✅ Default message
        if (out.isEmpty()) {
            Suggestion ok = new Suggestion();
            ok.id = 'ok-' + String.valueOf(Datetime.now().getTime());
            ok.message = 'All onboarding looks good!';
            ok.severity = 'Info';
            ok.actionType = 'none';
            out.add(ok);
        }

        return out;
    }

    // ---------------------------
    // MANAGER EMAIL FETCH
    // ---------------------------
    @AuraEnabled
    public static List<String> getManagerEmails(List<Id> employeeIds) {
        if (employeeIds == null || employeeIds.isEmpty()) return new List<String>();
        List<Employee__c> emps = [SELECT Manager__r.Email FROM Employee__c WHERE Id IN :employeeIds];
        Set<String> emails = new Set<String>();
        for (Employee__c e : emps) if (e.Manager__r?.Email != null) emails.add(e.Manager__r.Email);
        return new List<String>(emails);
    }

    // ---------------------------
    // SEND REMINDERS (NOW ALSO TO EMPLOYEES)
    // ---------------------------
    @AuraEnabled
    public static Integer sendManagerReminders(List<Id> employeeIds, List<String> overrideEmails) {
        if ((employeeIds == null || employeeIds.isEmpty()) && (overrideEmails == null || overrideEmails.isEmpty()))
            return 0;

        // Fetch employees and their managers
        List<Employee__c> emps = [
            SELECT Id, Name, Email__c, Start_Date__c, Manager__r.Email
            FROM Employee__c
            WHERE Id IN :employeeIds
        ];

        // 1️⃣ Send to override emails (HR manually provided)
        if (overrideEmails != null && !overrideEmails.isEmpty()) {
            Messaging.SingleEmailMessage msg = new Messaging.SingleEmailMessage();
            msg.setToAddresses(overrideEmails);
            msg.setSubject('Reminder: Pending Onboarding Items');
            msg.setPlainTextBody('Hello HR,\n\nPlease review pending onboarding tasks for your employees.\n\nRegards,\nCopilot');
            Messaging.sendEmail(new Messaging.SingleEmailMessage[]{ msg });
        }

        // 2️⃣ Send group emails to each manager
        Map<String, List<Employee__c>> byManager = new Map<String, List<Employee__c>>();
        for (Employee__c e : emps) {
            if (e.Manager__r?.Email != null) {
                if (!byManager.containsKey(e.Manager__r.Email)) byManager.put(e.Manager__r.Email, new List<Employee__c>());
                byManager.get(e.Manager__r.Email).add(e);
            }
        }

        List<Messaging.SingleEmailMessage> msgs = new List<Messaging.SingleEmailMessage>();
        for (String mgrEmail : byManager.keySet()) {
            List<Employee__c> l = byManager.get(mgrEmail);
            String body = 'Hello,\n\nThe following employees still have pending onboarding tasks:\n';
            for (Employee__c e : l) body += '- ' + e.Name + '\n';
            body += '\nPlease ensure they complete onboarding on time.\n\nRegards,\nCopilot';
            Messaging.SingleEmailMessage msg = new Messaging.SingleEmailMessage();
            msg.setToAddresses(new String[]{ mgrEmail });
            msg.setSubject('Reminder: Pending Onboarding Items');
            msg.setPlainTextBody(body);
            msgs.add(msg);
        }

        // 3️⃣ NEW: Send personalized reminder emails to each employee
        for (Employee__c e : emps) {
            if (String.isNotBlank(e.Email__c)) {
                String empBody = 'Hi ' + e.Name + ',\n\nThis is a friendly reminder to complete your onboarding tasks as soon as possible.'
                               + '\nIf you have any questions, please reach out to HR.'
                               + '\n\nStart Date: ' + (e.Start_Date__c != null ? e.Start_Date__c.format() : 'Not Set')
                               + '\n\nRegards,\nOnboarding Copilot';
                Messaging.SingleEmailMessage empMsg = new Messaging.SingleEmailMessage();
                empMsg.setToAddresses(new String[]{ e.Email__c });
                empMsg.setSubject('Action Required: Complete Your Onboarding Tasks');
                empMsg.setPlainTextBody(empBody);
                msgs.add(empMsg);
            }
        }

        // Send all messages
        if (!msgs.isEmpty()) {
            try {
                Messaging.sendEmail(msgs);
                return msgs.size();
            } catch (Exception ex) {
                System.debug('Email send error: ' + ex.getMessage());
                return 0;
            }
        }
        return 0;
    }
}
